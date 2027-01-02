import Foundation

public enum CommandMenu: String, CaseIterable, Codable, Sendable {
    case app = "SingBing", edit = "Edit", view = "View", controls = "Controls", library = "Library", window = "Window", help = "Help"
}

/// Everything the app can be told to do without naming a song. Menus, keys, Command+K and help all read this one list.
/// The raw values are stored with changed shortcuts, so they never change.
public enum AppCommand: String, CaseIterable, Codable, Sendable, Identifiable {
    case settings, trackpadClicks
    case chooseFolder, rescan, newPlaylist, importPlaylists
    case showAllMusic, showLocalOnly, showAppleMusicOnly
    case commandSearch, undoQueue, redoQueue, clearUpNext
    case showLibrary, showPlaylists, showNowPlaying, goBack, goForward, toggleQueue, toggleAppearance, karaoke, insideTheSong, equalizer, equalizerMono
    case layoutReading, layoutStage, layoutParty, editCards, originalCards
    case visualizerOff, visualizerHalftone, visualizerRibbons, visualizerContour, visualizerStrings, fullScreenVisualizer, fullScreen
    case intensityAuto, presetCalm, presetStandard, presetVivid, presetStill, anotherPairing
    case stripBottom, stripTop, stripLeft, stripRight
    case playPause, next, previous, back10, forward10, playAlbumAgain
    case volumeUp, volumeDown, mute
    case shuffleOff, shuffleSongs, shuffleAlbums, shuffleSpaced
    case repeatOff, repeatAll, repeatOne
    case stopAfterSong, stopAfterAlbum
    case sleep15, sleep30, sleep60, sleepOff
    case favorite, addToPlaylist, goToAlbum, goToArtist
    case miniPlayer
    case help, allShortcuts, errorLog

    public var id: String { rawValue }
    public var title: String { info.title }
    public var menu: CommandMenu { info.menu }
    public var defaultKey: KeyPress? { info.key }
    /// Other words people may type for it.
    public var searchWords: String { info.words }
    /// What it does, in one sentence.
    public var explanation: String { info.help }

    struct Info {
        var title: String, menu: CommandMenu, key: KeyPress?, words: String, help: String
        init(_ title: String, _ menu: CommandMenu, _ key: KeyPress? = nil, _ words: String, _ help: String) {
            (self.title, self.menu, self.key, self.words, self.help) = (title, menu, key, words, help)
        }
    }

    /// A switch, so that a new command can't be left without its words.
    var info: Info {
        switch self {
        case .settings: Info("Settings…", .app, .init(",", .command), "open go preferences options configure", "Opens the settings.")
        case .trackpadClicks: Info("Trackpad Clicks", .app, nil, "haptic feedback tap feel vibration off", "Switches the small taps in the trackpad at stops and ends on or off.")
        case .chooseFolder: Info("Choose Music Folder…", .library, .init("o", .command), "open directory location library source", "Picks the folder SingBing plays from, which is only ever read.")
        case .rescan: Info("Look for New Music", .library, .init("r", .command), "rescan refresh reload update scan sync library", "Checks the music folder for new, changed and missing songs.")
        case .newPlaylist: Info("New Playlist", .library, .init("n", [.command, .shift]), "create make add list", "Makes a playlist for songs you own and lets you name it.")
        case .importPlaylists: Info("Import Playlists…", .library, .init("o", [.command, .shift]), "apple music itunes xml m3u file bring add open", "Brings in or updates playlists from a file that the Music app or another player has saved.")
        case .showAllMusic: Info("All Music", .library, nil, "filter show both everything local files apple", "Shows your own files and your Apple Music downloads together in the library.")
        case .showLocalOnly: Info("Local Files Only", .library, nil, "filter show own hide apple music downloads", "Shows only your own files in the library, without Apple Music downloads.")
        case .showAppleMusicOnly: Info("Apple Music Only", .library, nil, "filter show downloads hide local files", "Shows only your Apple Music downloads in the library.")
        case .commandSearch: Info("Search and Commands", .edit, .init("k", .command), "find command palette spotlight", "Opens the search field, which finds music in your library and in Apple Music, and runs every command.")
        case .undoQueue: Info("Undo", .edit, .init("z", .command), "revert restore mistake queue playlist look change", "Takes back the last change to the queue, a playlist or the look.")
        case .redoQueue: Info("Redo", .edit, .init("z", [.command, .shift]), "repeat again restore queue playlist look change", "Brings back the change you just undid.")
        case .clearUpNext: Info("Clear Up Next", .edit, .init(.delete, [.command, .shift]), "empty remove delete queue", "Removes the songs in Up Next, and leaves the rest of the queue.")
        case .showLibrary: Info("Library", .view, .init("1", .command), "open go show page albums artists songs genres browse", "Shows your albums, artists, songs, genres and composers.")
        case .showPlaylists: Info("Playlists", .view, .init("2", .command), "open go show page lists", "Shows your playlists.")
        case .showNowPlaying: Info("Now Playing", .view, .init("3", .command), "open go show page current song cover lyrics cards", "Shows the playing song with its cover, cards and queue.")
        case .goBack: Info("Back", .view, .init("[", .command), "go return before page place history", "Goes back to the album, artist or list you came from.")
        case .goForward: Info("Forward", .view, .init("]", .command), "go again page place history", "Goes forward again after going back.")
        case .toggleQueue: Info("Show Queue", .view, .init("q"), "hide toggle up next list side panel", "Shows or hides the queue beside the page.")
        case .toggleAppearance: Info("Show Appearance", .view, .init("a", [.command, .option]), "hide toggle panel colors look theme design customize", "Opens or closes the panel for colors, motion, gaps and the strip.")
        case .layoutReading: Info("Default Layout", .view, .init("1", [.command, .option]), "reading standard normal cards lyrics text arrangement", "Shows the cover, the lyrics with the credits, and the queue in Now Playing.")
        case .layoutStage: Info("Stage Layout", .view, .init("2", [.command, .option]), "cards cover picture arrangement", "Fills Now Playing with the visualizer, with the title and one line of the lyrics.")
        case .layoutParty: Info("Party Layout", .view, .init("3", [.command, .option]), "cards queue friends arrangement", "Shows the cover, a large queue, the visualizer and a clock in Now Playing.")
        case .editCards: Info("Edit Now Playing Cards…", .view, nil, "edit cards widgets customize customise arrange layout add remove move resize size tiles", "Lets you add, remove, move and size the cards of Now Playing.")
        case .originalCards: Info("Restore Original Now Playing Layout", .view, nil, "reset default cards widgets arrangement", "Puts the cards of Now Playing back where they were at first.")
        case .karaoke: Info("Karaoke", .view, .init("k", [.command, .shift]), "sing along singer voice vocals lyrics words microphone instrumental quiet remove", "Turns the singer down by any amount, and shows the words in large letters.")
        case .insideTheSong: Info("Inside the Song", .view, .init("i", .command), "parts stems split apart voice drums bass instruments mix separate isolate solo", "Takes the song apart into voice, drums, bass and the rest, to move each of them.")
        case .equalizer: Info("EQ", .view, .init("e", .command), "equalizer equaliser mixer sound bass treble mids frequency band fader meter spectrum loudness tone", "Opens or closes the page that shapes the sound, with live meters.")
        case .equalizerMono: Info("EQ in Black and White", .view, .init("c", [.command, .option]), "equalizer mono technical colorless monochrome style color", "Switches the EQ between its colors and black and white.")
        case .visualizerOff: Info("Visualizer Off", .view, .init("0", [.command, .control]), "none hide stop viz effects animation", "Turns the visualizer off, which saves battery.")
        case .visualizerHalftone: Info("Halftone Visualizer", .view, .init("1", [.command, .control]), "dots viz effects animation", "Draws the music as a field of dots that grow and shrink.")
        case .visualizerRibbons: Info("Ribbons Visualizer", .view, .init("2", [.command, .control]), "waves bands viz effects animation", "Draws the music as flowing ribbons.")
        case .visualizerContour: Info("Contour Visualizer", .view, .init("3", [.command, .control]), "lines map viz effects animation", "Draws the music as drifting contour lines, like a map.")
        case .visualizerStrings: Info("Strings Visualizer", .view, .init("4", [.command, .control]), "ball lines viz effects animation", "Draws the music as upright strings that a tumbling ball sets swinging.")
        case .fullScreenVisualizer: Info("Full-Screen Visualizer", .view, .init("f", [.command, .shift]), "fullscreen whole big viz effects animation", "Fills the whole screen with the visualizer, or ends that.")
        case .fullScreen: Info("Enter Full Screen", .view, .init("f", [.command, .control]), "fullscreen whole big window maximize", "Gives SingBing the whole screen, or goes back to the window.")
        case .presetCalm: Info("Calm Colors", .view, nil, "preset quiet slow soft relaxed appearance motion", "Sets the colors to soft tones and slow movement.")
        case .presetStandard: Info("Standard Colors", .view, nil, "preset default normal reset appearance motion", "Sets the colors and their movement back to the normal mix.")
        case .intensityAuto: Info("Automatic Intensity", .view, nil, "auto intensity song decides strength motion appearance", "Lets each song set how strong its colors and visualizer are.")
        case .presetVivid: Info("Vivid Colors", .view, nil, "preset bright strong bold lively appearance motion", "Sets the colors to strong tones that follow the music closely.")
        case .presetStill: Info("Still Colors", .view, nil, "preset static frozen none reduce appearance motion", "Keeps the album's colors and stops their movement.")
        case .anotherPairing: Info("Another Color Pairing", .view, .init("p", [.command, .option]), "palette scheme album change new different shuffle theme", "Tries another set of colors for the playing album and remembers it.")
        case .stripBottom: Info("Strip at the Bottom", .view, .init(.down, [.command, .control]), "controls bar move position edge player", "Puts the control strip along the bottom edge.")
        case .stripTop: Info("Strip at the Top", .view, .init(.up, [.command, .control]), "controls bar move position edge player", "Puts the control strip along the top edge.")
        case .stripLeft: Info("Strip at the Left", .view, .init(.left, [.command, .control]), "controls bar move position edge player side", "Puts the control strip upright along the left edge.")
        case .stripRight: Info("Strip at the Right", .view, .init(.right, [.command, .control]), "controls bar move position edge player side", "Puts the control strip upright along the right edge.")
        case .playPause: Info("Play", .controls, .init(.space), "pause resume start stop toggle", "Starts the music or pauses it.")
        case .next: Info("Next Song", .controls, .init(.right, .command), "play skip forward track", "Goes to the next song in the queue.")
        case .previous: Info("Previous Song", .controls, .init(.left, .command), "last back restart track", "Goes back to the start of the song, or to the song before it.")
        case .back10: Info("Back 10 Seconds", .controls, .init(.left), "rewind seek jump", "Jumps back 10 seconds.")
        case .forward10: Info("Forward 10 Seconds", .controls, .init(.right), "fast seek jump ahead skip", "Jumps ahead 10 seconds.")
        case .playAlbumAgain: Info("Play the Album Again", .controls, .init("r", [.command, .option]), "replay restart repeat record beginning", "Starts the playing album from its first song.")
        case .volumeUp: Info("Volume Up", .controls, .init(.up, .command), "louder increase raise sound", "Makes the music a little louder.")
        case .volumeDown: Info("Volume Down", .controls, .init(.down, .command), "quieter softer decrease lower sound", "Makes the music a little quieter.")
        case .mute: Info("Mute", .controls, .init(.down, [.command, .option]), "unmute silence silent sound off quiet", "Silences the music, or brings back the earlier volume.")
        case .shuffleOff: Info("Shuffle Off", .controls, nil, "no unshuffle order normal random", "Brings back the order the songs had before shuffling.")
        case .shuffleSongs: Info("Shuffle Songs", .controls, .init("s", [.command, .shift]), "random mix on", "Plays the remaining songs in random order.")
        case .shuffleAlbums: Info("Shuffle Albums", .controls, nil, "random mix records whole", "Plays whole albums in random order, each from first song to last.")
        case .shuffleSpaced: Info("Shuffle Spaced", .controls, nil, "random mix artists apart spread smart", "Plays in random order and keeps songs by the same artist apart.")
        case .repeatOff: Info("Repeat Off", .controls, nil, "no loop end once", "Stops when the queue has ended.")
        case .repeatAll: Info("Repeat All", .controls, nil, "loop queue on again", "Starts the queue over when it has ended.")
        case .repeatOne: Info("Repeat One", .controls, nil, "loop song same track again on", "Plays the same song over and over.")
        case .stopAfterSong: Info("Stop After This Song", .controls, .init("s", [.command, .option]), "end pause current track finish", "Stops the music when the playing song has ended.")
        case .stopAfterAlbum: Info("Stop After This Album", .controls, .init("s", [.command, .option, .shift]), "end pause current record finish", "Stops the music when the playing album has ended.")
        case .sleep15: Info("Sleep Timer: 15 Minutes", .controls, nil, "bed night stop", "Stops the music in 15 minutes.")
        case .sleep30: Info("Sleep Timer: 30 Minutes", .controls, nil, "bed night stop half hour", "Stops the music in 30 minutes.")
        case .sleep60: Info("Sleep Timer: 1 Hour", .controls, nil, "bed night stop 60 minutes", "Stops the music in an hour.")
        case .sleepOff: Info("Sleep Timer Off", .controls, nil, "cancel end bed night stop", "Cancels the sleep timer, so the music plays on.")
        case .favorite: Info("Add to Favorites", .library, .init("f"), "favorite favourite love like heart star remove", "Marks the playing song as a favorite, or takes the mark away.")
        case .addToPlaylist: Info("Add to Playlist…", .library, .init("p", [.command, .shift]), "put save current playing song list", "Puts the playing song into one of your own playlists.")
        case .goToAlbum: Info("Go to Playing Album", .library, .init("l", .command), "show open current record", "Opens the album of the playing song in the library.")
        case .goToArtist: Info("Go to Playing Artist", .library, .init("l", [.command, .shift]), "show open current band singer", "Opens the artist of the playing song in the library.")
        case .miniPlayer: Info("Mini Player", .window, .init("m", [.command, .shift]), "small compact little window", "Opens or closes a small player that floats above the other windows.")
        case .help: Info("SingBing Help", .help, .init("/", [.command, .option]), "manual guide how instructions support", "Opens the manual, which can be searched.")
        case .allShortcuts: Info("All Keyboard Shortcuts", .help, .init("/", .command), "keys hotkeys list cheat sheet", "Shows every command with its key.")
        case .errorLog: Info("Error Log", .help, nil, "problem report details copy support diagnostics failed bug", "Shows what went wrong lately, to read or copy.")
        }
    }
}

extension AppCommand {
    /// What it does can be seen only in the main window, so a closed one is opened for it.
    public var needsMainWindow: Bool {
        switch self {
        case .newPlaylist, .importPlaylists, .showAllMusic, .showLocalOnly, .showAppleMusicOnly, .commandSearch,
             .showLibrary, .showPlaylists, .showNowPlaying, .goBack, .goForward, .toggleQueue, .toggleAppearance, .karaoke, .insideTheSong, .equalizer, .equalizerMono,
             .layoutReading, .layoutStage, .layoutParty, .editCards, .originalCards,
             .visualizerOff, .visualizerHalftone, .visualizerRibbons, .visualizerContour, .visualizerStrings, .fullScreenVisualizer, .fullScreen,
             .intensityAuto, .presetCalm, .presetStandard, .presetVivid, .presetStill, .anotherPairing, .stripBottom, .stripTop, .stripLeft, .stripRight,
             .addToPlaylist, .goToAlbum, .goToArtist, .allShortcuts: true
        case .settings, .trackpadClicks, .chooseFolder, .rescan, .undoQueue, .redoQueue, .clearUpNext,
             .playPause, .next, .previous, .back10, .forward10, .playAlbumAgain, .volumeUp, .volumeDown, .mute,
             .shuffleOff, .shuffleSongs, .shuffleAlbums, .shuffleSpaced, .repeatOff, .repeatAll, .repeatOne,
             .stopAfterSong, .stopAfterAlbum, .sleep15, .sleep30, .sleep60, .sleepOff, .favorite, .miniPlayer, .help, .errorLog: false
        }
    }
}

/// What the search and the menus need to know about the app at this moment.
public struct CommandContext: Hashable, Sendable {
    public var isPlaying = false
    /// A song is loaded, playing or paused.
    public var hasSong = false
    /// The loaded song belongs to an album that the library has.
    public var hasAlbum = false
    /// The library has its artist.
    public var hasArtist = false
    /// There is something that play could start with.
    public var hasPlayable = true
    public var hasAppleMusic = true
    public var canGoBack = false
    public var canGoForward = false
    /// Not at the end of the roller already.
    public var canTurnUp = true
    public var canTurnDown = true
    /// The Mac's own setting lets the trackpad click.
    public var canClick = true
    public var hasSleepTimer = false
    /// The music folder is being looked through because somebody asked for it.
    public var isLooking = false
    public var hasFolder = true
    /// Songs the person added to the queue.
    public var upNextCount = 0
    public var canUndo = false
    public var canRedo = false
    /// The equalizer lies over the page and leaves no room for the queue.
    public var hasNoQueue = false
    /// Somebody arranged the cards of Now Playing.
    public var hasOwnCards = false
    /// What undo and redo would do, such as "Move 3 Songs".
    public var undoName: String?
    public var redoName: String?
    /// What is on or chosen right now: the page, the layout, the strip's edge, shuffle, repeat, a running sleep timer,
    /// the shown queue, mute, favorite. Menus put a check mark on these.
    public var active: Set<AppCommand> = []
    public init() {}

    public func isActive(_ command: AppCommand) -> Bool { active.contains(command) }

    public func isAvailable(_ command: AppCommand) -> Bool {
        switch command {
        case .next, .previous, .back10, .forward10, .stopAfterSong, .favorite, .addToPlaylist: hasSong
        case .goToArtist: hasSong && hasArtist
        case .playAlbumAgain, .goToAlbum, .stopAfterAlbum, .anotherPairing: hasSong && hasAlbum
        case .sleep15, .sleep30, .sleep60: hasSong
        case .sleepOff: hasSleepTimer
        case .playPause: hasSong || hasFolder && hasPlayable
        case .rescan: hasFolder && !isLooking
        // The one that is chosen stays available, or nobody could see that it is.
        case .showLocalOnly, .showAppleMusicOnly: hasAppleMusic || isActive(command)
        case .toggleQueue: !hasNoQueue
        // It would take the room that the cards need.
        case .toggleAppearance: !isActive(.editCards)
        case .originalCards: hasOwnCards
        case .karaoke, .insideTheSong: hasSong || isActive(command)
        case .goBack: canGoBack
        case .goForward: canGoForward
        case .volumeUp: canTurnUp
        case .volumeDown: canTurnDown
        case .trackpadClicks: canClick
        case .clearUpNext: upNextCount > 0
        case .undoQueue: canUndo
        case .redoQueue: canRedo
        default: true
        }
    }

    /// The name that says what happens now, such as "Pause" while music plays.
    public func title(of command: AppCommand) -> String {
        switch command {
        case .playPause where isPlaying: "Pause"
        case .undoQueue: undoName.map { "Undo " + $0 } ?? command.title
        case .redoQueue: redoName.map { "Redo " + $0 } ?? command.title
        case .toggleQueue where isActive(command): "Hide Queue"
        case .toggleAppearance where isActive(command): "Hide Appearance"
        case .equalizer where isActive(command): "Close EQ"
        case .editCards where isActive(command): "Done Editing Cards"
        case .karaoke where isActive(command): "Close Karaoke"
        case .insideTheSong where isActive(command): "Close Inside the Song"
        case .mute where isActive(command): "Unmute"
        case .trackpadClicks: isActive(command) ? "Turn Trackpad Clicks Off" : "Turn Trackpad Clicks On"
        case .favorite where isActive(command): "Remove from Favorites"
        case .fullScreenVisualizer where isActive(command): "End Full-Screen Visualizer"
        case .fullScreen where isActive(command): "Exit Full Screen"
        case .miniPlayer where isActive(command): "Close Mini Player"
        default: command.title
        }
    }
}
