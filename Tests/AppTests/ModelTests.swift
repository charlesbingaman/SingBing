import AppSecurity
import Commands
import Foundation
@testable import MusicLibrary
import Playback
import Shared
@testable import SingBing
import Testing

/// What the model answers, without a window.
extension AppTests {
    @Test func noticesHaveAnActionAndAreReadAloud() async throws {
        let app = try await Self.app(), normal = app.announce
        defer { app.announce = normal }
        var heard: [String] = [], pressed = 0
        app.announce = { heard.append($0) }
        app.say("One"); let first = app.notice
        app.say("One"); #expect(app.notice != first, "The same words again are a new notice")
        app.say("Two", action: .init(title: "Do") { pressed += 1 })
        #expect(heard == ["One", "One", "Two"] && app.notice?.action?.title == "Do")
        try await Task.sleep(for: .seconds(4.7))
        #expect(app.notice?.text == "Two", "One with a button stays longer")
        app.pressNotice()
        #expect(pressed == 1 && app.notice == nil)
        app.say("Three"); app.dismissNotice()
        #expect(app.notice == nil)
    }

    @Test func undoNamesEveryStep() async throws {
        let app = try await Self.app(), all = try await app.library.tracks(sort: .title)
        app.play(Array(all.prefix(6)), from: QueueSource(kind: .songs, name: "Songs"), at: 0)
        #expect(app.undoName == "Play Songs")
        app.playNext([all[20], all[21]])
        #expect(app.undoName == "Add 2 Songs to Up Next" && app.notice?.action?.title == "Undo")
        app.pressNotice()
        #expect(app.player.queue.upNext.isEmpty && app.notice == nil && app.redoName == "Add 2 Songs to Up Next")
        #expect(app.commandContext.title(of: .redoQueue) == "Redo Add 2 Songs to Up Next")
        app.perform(.redoQueue)
        #expect(app.player.queue.upNext.count == 2 && app.notice?.text == "Redid adding 2 songs to Up Next")
        app.undo(isSeen: true)
        #expect(app.player.queue.upNext.isEmpty && app.notice == nil, "Where the list itself answers, no notice is needed")
        app.redo()
        // Nothing changed, so there is no step that would do nothing.
        app.perform(.shuffleOff)
        #expect(app.undoName == "Add 2 Songs to Up Next")
        // As from Control Center, past the model.
        app.player.edit { queue, _ in queue.setShuffle(.songs) }
        #expect(app.undoName == "Shuffle Songs" && app.lastQueueChange == .shuffle)
        app.undo()
        #expect(app.player.queue.shuffle == .off && app.undoName == "Add 2 Songs to Up Next")
        // A button for an older step leaves with the next one.
        app.playNext([all[22]])
        app.perform(.clearUpNext)
        #expect(app.notice?.action == nil && app.undoName == "Clear 3 Songs")
    }

    @Test func theLookCanBeUndone() async throws {
        let app = try await Self.app(), before = app.settings.choices
        defer { app.settings.choices = before }
        let edge: Edge = before.edge == .top ? .left : .top
        app.perform(edge.command)
        #expect(app.settings.choices.edge == edge && app.undoName == edge.command.title)
        app.undo()
        #expect(app.settings.choices.edge == before.edge)
        app.redo()
        #expect(app.settings.choices.edge == edge)
        // One drag of a slider is one step.
        let energy = app.settings.choices.energy
        for step in 1...10 { app.settings.choices.energy = Double(step) * 0.083 }
        app.undo()
        #expect(app.settings.choices.energy == energy && app.undoName == edge.command.title)
        app.resetLook()
        #expect(app.canUndoLook && app.undoName == "Reset of the Look")
        app.undo()
        #expect(app.settings.choices.edge == edge && !app.canUndoLook)
        // What isn't the look makes no step.
        app.settings.choices.largeRows.toggle()
        #expect(app.undoName == edge.command.title)
    }

    @Test func playlistStepsCanBeUndone() async throws {
        let app = try await Self.app(), all = try await app.library.tracks(sort: .title)
        app.createPlaylist(named: "Porch Light", with: [all[3].id, all[1].id])
        try await Self.until("the list") { app.browser.playlists.contains { $0.name == "Porch Light" } && app.undoName == "New Playlist Porch Light" }
        let list = try #require(app.browser.playlists.first { $0.name == "Porch Light" })
        app.sort(list, by: .title, descending: true)
        try await Self.until("the sort") { app.undoName == "Sort Porch Light" }
        app.undo()
        try await Self.until("the old order") { app.notice?.text == "Undid sorting Porch Light" }
        #expect(try await app.library.playlist(list.id)?.sort == list.sort)
        app.undo()
        try await Self.until("no list") { !app.browser.playlists.contains { $0.id == list.id } && app.redoName == "New Playlist Porch Light" }
        #expect(app.browser.place != .playlist(list.id))
        app.redo()
        try await Self.until("the list again") { app.browser.playlists.contains { $0.name == "Porch Light" } && app.undoName == "New Playlist Porch Light" }
        #expect(try await app.library.entries(of: list.id).count == 2)
        app.undo()
        try await Self.until("the end") { !app.browser.playlists.contains { $0.id == list.id } && app.redoName != nil }
    }

    @Test func backAndForwardAreCommands() async throws {
        let app = try await Self.app()
        app.panel = nil
        app.perform(.showLibrary)
        let artist = Place.artist(try #require(app.index.all.values.first?.shownAlbumArtist))
        app.open(.section(.artists)); app.open(artist)
        #expect(app.commandContext.isAvailable(.goBack) && !app.commandContext.isAvailable(.goForward))
        app.perform(.goBack)
        #expect(app.browser.place == .section(.artists) && app.commandContext.isAvailable(.goForward))
        app.perform(.goForward)
        #expect(app.browser.place == artist)
        app.perform(.showNowPlaying)
        app.perform(.goBack)
        #expect(app.page == .library && app.browser.place == artist, "From another page back to the place")
    }

    @Test func lookingForMusicTellsTheTruth() async throws {
        #expect(AppModel.words(for: ScanSummary()) == nil)
        var summary = ScanSummary()
        summary.added = 1; #expect(AppModel.words(for: summary) == "1 new song.")
        (summary.added, summary.missing) = (3, 1); #expect(AppModel.words(for: summary) == "3 new songs, 1 gone.")
        (summary.added, summary.missing) = (0, 2); #expect(AppModel.words(for: summary) == "2 songs gone.")
        let app = try await Self.app()
        #expect(await app.lookForNewMusic() == "The library is up to date.")
        #expect(app.notice?.text == "The library is up to date" && app.reading == nil && !app.isLookingForMusic)
    }

    /// The folder is renamed, as if its disk were pulled out.
    @Test func aFolderThatIsAwayIsToldUntilItIsBack() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing away test " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let music = base.appending(path: "Music", directoryHint: .isDirectory), away = base.appending(path: "Elsewhere", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
        let folder = MusicFolder(storage: storage, bookmarks: DemoBookmarks())
        try folder.choose(music)
        let app = try AppModel(storage: storage, folder: folder, isDemo: true)
        app.player.volume.isMuted = true
        try await Self.until("the library") { app.index.all.count >= 76 && app.reading == nil }
        try FileManager.default.moveItem(at: music, to: away)
        await app.disksChanged()
        try await Self.until("the lasting notice") { app.notice?.text.contains("is away") == true && app.notice?.action?.title == "Try again" }
        #expect(app.index.all.count >= 76, "The library stays")
        #expect(await app.lookForNewMusic().contains("still away"))
        #expect(app.notice?.isProblem == true && app.reading == nil)
        app.dismissNotice()
        #expect(app.notice?.text.contains("is away") == true)
        // Songs fail now. That is one notice in the end, and the music stops.
        app.play(Array(app.index.all.values.filter { $0.canPlay }.prefix(8)), from: QueueSource(kind: .songs, name: "Songs"), at: 0)
        try await Self.until("the music to stop") { app.notice?.text == "The music stopped, because 5 songs in a row couldn't be played. Your music folder is away." }
        #expect(!app.player.isPlaying && app.notice?.action?.title == "Try again")
        try FileManager.default.moveItem(at: away, to: music)
        await app.disksChanged()
        try await Self.until("the folder") { if case .ready = app.folderStatus { app.notice?.text.contains("is away") != true } else { false } }
        #expect(app.index.all.count >= 76)
    }

    @Test func stopsAndTheSleepTimerAreShownAsTheyAre() async throws {
        let app = try await Self.app(), all = try await app.library.tracks(sort: .title)
        app.play(Array(all.prefix(5)), from: QueueSource(kind: .songs, name: "Songs"), at: 0)
        let later = app.player.queue.rest[1]
        app.toggleStop(after: later)
        #expect(app.stopText == "After \(all[2].title)" && app.player.queue.stopItem == later.id && !app.commandContext.isActive(.stopAfterSong))
        app.perform(.stopAfterSong)
        #expect(app.stopText == "This song" && app.commandContext.isActive(.stopAfterSong), "The command means this song, it doesn't take away the other")
        app.perform(.stopAfterSong)
        #expect(app.stopText == nil)

        app.perform(.sleep60)
        #expect(app.sleepMinutes == 60 && app.sleepText != nil && app.commandContext.isActive(.sleep60) && !app.commandContext.isActive(.sleep30))
        app.sleep(45)
        #expect(app.commandContext.active.isDisjoint(with: [.sleep15, .sleep30, .sleep60]) && app.commandContext.isAvailable(.sleepOff))
        app.perform(.sleepOff)
        #expect(app.sleepText == nil && app.sleepMinutes == nil && !app.commandContext.isAvailable(.sleepOff))
    }

    /// Without a window of its own, the test only hears which one was asked for.
    @Test func commandsForThePageOpenTheMainWindow() async throws {
        let app = try await Self.app(), old = app.openWindow
        defer { (app.openWindow, app.panel) = (old, nil) }
        var opened: [Windows] = []
        app.openWindow = { opened.append($0) }
        app.perform(.mute); app.perform(.mute)
        #expect(opened.isEmpty)
        app.perform(.showLibrary)
        #expect(opened == [.main])
    }

    @Test func theMiniPlayerAnswersKeysForTheMusic() {
        for command in [AppCommand.playPause, .next, .forward10, .volumeUp, .favorite] { #expect(Keys.isForMini(command)) }
        for command in [AppCommand.toggleQueue, .goBack, .visualizerRibbons, .settings] { #expect(!Keys.isForMini(command)) }
    }

    @Test func arrowKeysWalkAmongTheTiles() {
        let tiles = Tiles(), places = (0..<8).map { Place.genre("Genre \($0)") }
        var opened: Place?
        tiles.offer(places, columns: 3) { opened = $0 }
        #expect(!tiles.step(.right) && !tiles.openCursor(), "Before the ring is there, they move through the song")
        #expect(tiles.step(.down) && tiles.cursor == places[0])
        _ = tiles.step(.right); _ = tiles.step(.right); #expect(tiles.cursor == places[2])
        _ = tiles.step(.down); #expect(tiles.cursor == places[5])
        _ = tiles.step(.down); #expect(tiles.cursor == places[7], "The last row is shorter")
        _ = tiles.step(.down); _ = tiles.step(.right); #expect(tiles.cursor == places[7])
        #expect(tiles.openCursor() && opened == places[7])
        tiles.offer(places.reversed(), columns: 2) { _ in }
        #expect(tiles.cursor == places[7])
        tiles.withdraw(places.reversed())
        #expect(tiles.cursor == nil && !tiles.step(.down))
        tiles.offer(places, columns: 3) { _ in }
        #expect(tiles.cursor == places[7], "On the way back the ring is where Return was pressed")
        tiles.withdraw(places); tiles.offer(places, columns: 3) { _ in }
        #expect(tiles.cursor == nil, "Only once")
        // A second group begins with a new row: 0 1 2, 3, then 4 5 6, 7.
        tiles.offer([Array(places[..<4]), Array(places[4...])], columns: 3) { _ in }
        _ = tiles.step(.down); _ = tiles.step(.right); _ = tiles.step(.down); #expect(tiles.cursor == places[3])
        _ = tiles.step(.down); #expect(tiles.cursor == places[4])
        _ = tiles.step(.right); _ = tiles.step(.right); _ = tiles.step(.up); #expect(tiles.cursor == places[3])
        _ = tiles.step(.up); #expect(tiles.cursor == places[0])
    }

    @Test func whatWasUndoneIsSaidInASentence() {
        func said(_ name: String) -> String { UndoStep(name: name, what: .queue).said }
        #expect(said("Add 6 Songs to Up Next") == "adding 6 songs to Up Next")
        #expect(said("Add Song to Songs for Ada") == "adding a song to Songs for Ada", "The name of a playlist stays as it is")
        #expect(said("Play 3 Songs Now") == "playing 3 songs" && said("Play Brass Weather") == "playing Brass Weather")
        #expect(said("Move Song") == "moving a song" && said("Clear 1,204 Songs") == "clearing 1,204 songs")
        #expect(said("Shuffle Albums") == "shuffling albums" && said("Something Else") == "the last change")
        #expect(UndoStep(name: "New Playlist Evening", what: .made(PlaylistID())).said == "the new playlist Evening")
        #expect(UndoStep(name: "Gaps", what: .look(Choices(), isReset: false)).said == "the change to the look")
    }

    @Test func aNoticeOfOneSentenceHasNoFullStop() async throws {
        let app = try await Self.app()
        app.say("There are no songs here."); #expect(app.notice?.text == "There are no songs here")
        app.say("It stopped. Your folder is away."); #expect(app.notice?.text == "It stopped. Your folder is away.")
    }
}
