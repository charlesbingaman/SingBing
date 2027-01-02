import Foundation
import Shared

/// The help inside the app. Keys are never written into the text, because the person can change them:
/// each topic names its commands and the app shows them with the keys as they are now.
public enum Manual {
    public struct Topic: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let paragraphs: [String]
        /// Shown under the text, each with its key and its sentence.
        public let commands: [AppCommand]
    }

    /// Topics that hold every typed word, or the beginning of one, in the text or in the names of their commands.
    public static func topics(matching text: String) -> [Topic] {
        let words = String(text.prefix(200)).folded.split { !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return topics }
        let found = index.filter { entry in words.allSatisfy { word in entry.words.contains { $0.hasPrefix(word) } } }
        // A topic named after the word comes before one that only mentions it.
        func isNamed(_ topic: Topic) -> Bool { let title = topic.title.folded; return words.contains { title.contains($0) } }
        return found.map(\.topic).filter(isNamed) + found.map(\.topic).filter { !isNamed($0) }
    }

    private static let index = topics.map { topic in
        let text = ([topic.title] + topic.paragraphs + topic.commands.flatMap { [$0.title, $0.searchWords, $0.explanation] }).joined(separator: " ")
        return (topic: topic, words: Set(text.folded.split { !$0.isLetter && !$0.isNumber }))
    }

    public static let topics: [Topic] = [
        Topic(id: "start", title: "Your music folder", paragraphs: [
            "SingBing plays the music in a folder you choose. It reads that folder and never changes anything in it. Covers, corrected names, play counts and playlists are kept in SingBing's own storage.",
            "New and changed files are noticed while SingBing is open. You can also ask it to look again.",
            "Songs downloaded from Apple Music are locked by Apple. SingBing finds the same song in Apple Music and lets Apple's own player stream it, so these songs need the internet and your subscription. Apple doesn't hand out their sound, so they have a plain progress bar, no visualizer that follows the beat and a short gap between songs.",
        ], commands: [.chooseFolder, .rescan, .settings]),
        Topic(id: "search", title: "Search and commands", paragraphs: [
            "One field finds music in your library and in Apple Music, and controls the app. Type a name to look for it, or type what you want to happen. Small typing mistakes and a different word order are fine.",
            "You can add a number or a name: “volume 40”, “sleep in 20 min”, “skip to 1:30”, “play” with a song or album, “play next” or “queue” with a song, “add” with a song and “to up next” or “to queue”, “shuffle” with an artist, “go to” with an album, and “output” with a speaker.",
            "Begin with > to see only commands. An empty field shows what is useful at the moment.",
        ], commands: [.commandSearch]),
        Topic(id: "pages", title: "Pages", paragraphs: [
            "Library holds your albums, artists, songs, genres and composers. Playlists shows all your lists, and opens one when you click it. Now Playing shows the song with its cover, lyrics, facts and queue. The tabs are at the top left, and you can also tap the small cover in the control strip to open Now Playing.",
            "From the playing song you can jump to its album or its artist. Back returns to where you were, also with the side buttons of a mouse.",
        ], commands: [.showLibrary, .showPlaylists, .showNowPlaying, .goBack, .goForward, .goToAlbum, .goToArtist]),
        Topic(id: "origin", title: "Local files and Apple Music", paragraphs: [
            "If your folder holds Apple Music downloads, the side menu of the library has a switch for all music, local files or Apple Music. It counts for albums, artists, songs, genres, composers, favorites and the recently added, and SingBing remembers it.",
            "A song that you have both ways is shown once, as your own file. Search and playlists always cover all your music.",
        ], commands: [.showAllMusic, .showLocalOnly, .showAppleMusicOnly]),
        Topic(id: "playing", title: "Playing music", paragraphs: [
            "The control strip stays on every page. Tap, drag or swipe along the progress bar to move through the song, or jump 10 seconds at a time.",
            "Going back returns to the start of the song first. Do it again right away to reach the song before it.",
        ], commands: [.playPause, .next, .previous, .back10, .forward10, .playAlbumAgain]),
        Topic(id: "volume", title: "Volume", paragraphs: [
            "The volume is a roller. Swipe up or down on it, scroll with the pointer over it, or grab it and drag. This is SingBing's own volume, so other apps keep theirs. Only while an Apple Music song plays does it turn the whole Mac's volume, because Apple's player has none of its own.",
        ], commands: [.volumeUp, .volumeDown, .mute]),
        Topic(id: "queue", title: "The queue", paragraphs: [
            "Playing a song in an album queues the rest of that album. Add to Up Next puts songs right after the playing one, and then the album goes on where it was. Add to Queue puts them at the very end.",
            "Drag songs to change their order. Every change to the queue can be undone, as can changes to your playlists and to the look.",
        ], commands: [.toggleQueue, .clearUpNext, .undoQueue, .redoQueue]),
        Topic(id: "order", title: "Shuffle and repeat", paragraphs: [
            "There are three ways to shuffle: single songs, whole albums, or songs spaced so that one artist doesn't come twice in a row if it can be avoided. Turning shuffle off brings back the earlier order.",
            "Repeat plays the whole queue again, or only the one song.",
        ], commands: [.shuffleSongs, .shuffleAlbums, .shuffleSpaced, .shuffleOff, .repeatAll, .repeatOne, .repeatOff]),
        Topic(id: "stopping", title: "Stopping by itself", paragraphs: [
            "The music can stop after this song, after this album, or after a while. For another length of time, open the search field and type “sleep” with the minutes.",
        ], commands: [.stopAfterSong, .stopAfterAlbum, .sleep15, .sleep30, .sleep60, .sleepOff]),
        Topic(id: "lists", title: "Playlists and favorites", paragraphs: [
            "Make as many playlists as you like from songs you own. Use the plus button in the side menu, choose Add to Playlist on a song, or drag songs onto a playlist or onto the word Playlists. They live in SingBing and don't touch your music files. Apple Music downloads can't be in them, but they can go in the queue.",
            "Playlists at the top always leads to the page with all of them. From inside one, the word Playlists beside its name leads there too. That page can be sorted by name, last change, age, number of songs or length.",
            "Every playlist can be sorted by name, artist, album, date added, release year or length, and SingBing remembers it. Its own order stays as it was: choose Playlist order to see it again, and to drag songs to another place. Playing a playlist queues it in the order you see.",
            "Mark songs you love as favorites to find them again quickly.",
        ], commands: [.newPlaylist, .addToPlaylist, .favorite]),
        Topic(id: "import", title: "Playlists from Apple Music", paragraphs: [
            "Choose Import Playlists and press Read from Apple Music. SingBing only reads there. If that doesn't work, use a file: in the Music app, choose File, then Library, then Export Library, and save the file. It holds all your playlists and no music. Export Playlist, in the same menu, saves a single one: choose XML as its format. Then import that file here and pick the lists you want.",
            "Apple Music playlists can be looked at and sorted here, but not changed. Once one plays, you can put its songs in any order in the queue. Later changes in Apple Music don't arrive by themselves: import them again to update them.",
            "Apple Music playlists keep all their songs. One that isn't in your music folder streams from Apple Music, so it needs the internet and your subscription. It is in its playlists and in search, not in your albums. Playlists from other players work too, if they are saved as M3U or M3U8. Those become your own, hold only songs in your music folder, and can be edited.",
        ], commands: [.importPlaylists]),
        Topic(id: "layouts", title: "Now Playing layouts", paragraphs: [
            "There are three ways to arrange Now Playing. Reading shows the lyrics and credits beside the cover and the queue. Stage fills the page with the visualizer. Party has a large queue, the visualizer and a clock.",
            "The first of them can be rearranged. Choose Edit Now Playing Cards in the View menu, or press Edit cards in the Appearance panel. Drag a card to move it, drag its lower right corner to size it, and press the minus sign to take it away. What is not on the page waits in the bar below. Every step can be undone, and Original layout brings back how it was at first.",
        ], commands: [.layoutReading, .layoutStage, .layoutParty, .editCards, .originalCards]),
        Topic(id: "color", title: "Living color", paragraphs: [
            "The colors begin with the album cover and add others that suit it. They move with the song's tempo, beat and mood. If you don't like the colors of an album, ask for another pairing, and SingBing remembers it.",
            "Four presets set how strong and how lively this is. The Appearance panel has every part of it on its own.",
        ], commands: [.toggleAppearance, .intensityAuto, .presetCalm, .presetStandard, .presetVivid, .presetStill, .anotherPairing]),
        Topic(id: "visualizer", title: "Visualizers", paragraphs: [
            "Halftone draws the music as dots, Ribbons as flowing bands, Contour as the lines of a map and Strings as upright strings that a ball sets swinging. Each can fill the whole screen. Visualizers use more battery than a still page.",
        ], commands: [.visualizerHalftone, .visualizerRibbons, .visualizerContour, .visualizerStrings, .visualizerOff, .fullScreenVisualizer]),
        Topic(id: "karaoke", title: "Karaoke", paragraphs: [
            "Press the microphone at the top of the lyrics on Now Playing. Karaoke shows the words in large letters and lets you turn the singer down by any amount. Drag the bar at the bottom, or press one of the three words below it: Gone, Guide or Full. Guide leaves enough of the singer to follow.",
            "The ring at the right moves with the singer, also when you can't hear them. It shows when to come in. Minus and equals change the voice, and 0 takes it away and brings it back.",
            "SingBing takes the song apart on this Mac, while Karaoke is open. Nothing is sent anywhere, and the song's file isn't changed. The words of an Apple Music song still show. Only its voice can't be turned down, because Apple gives no sound data for it.",
        ], commands: [.karaoke]),
        Topic(id: "inside", title: "Inside the Song", paragraphs: [
            "The song comes apart into the voice, the drums, the bass and the rest. You are the dot in the middle. Drag one closer to hear it louder, or to another side to hear it from there. Flick it off the stage to remove it, and press its spark at the edge to bring it back. Hold one still to hear it alone.",
            "Press the black to put the song together again. To go inside, press the button with four dots at the top right of a large visualizer, or hold anywhere on it.",
            "With the keyboard, 1 to 4 pick a part, and the arrow keys move it. Plus and minus bring it nearer or farther, M removes it or brings it back, S plays it alone while you hold it, and R puts all four back in their places.",
            "Songs from Apple Music can't be taken apart.",
        ], commands: [.insideTheSong]),
        Topic(id: "equalizer", title: "EQ", paragraphs: [
            "The button with the sliders on the control strip opens the EQ. Drag a dot up to make that part of the sound louder, or down to make it quieter. Drag it sideways for another pitch. The mixer below has a fader for each of the eight bands. You can mute a band or listen to it alone.",
            "The meters show what you hear, while it plays. A and B keep two settings to compare. Presets can be saved, and a setting can be kept for one album or one speaker.",
            "The symbol at the top switches between color and black and white. Songs from Apple Music play through Apple's own player, so the EQ can't change them.",
        ], commands: [.equalizer, .equalizerMono]),
        Topic(id: "strip", title: "Where the controls are", paragraphs: [
            "The control strip can sit on any edge of the window. At the left or right it stands upright.",
            "In full screen the space between the parts is black, or frosted glass in the colors of the music. In a window it is frosted glass that lets through what is behind SingBing. You can change both in the Appearance panel.",
        ], commands: [.stripBottom, .stripTop, .stripLeft, .stripRight, .fullScreen]),
        Topic(id: "window", title: "The small player", paragraphs: [
            "The mini player keeps the song and its controls in a small window while you do something else.",
        ], commands: [.miniPlayer]),
        Topic(id: "keys", title: "Keyboard and help", paragraphs: [
            "Every command can have a key, and you can change the keys in Settings under Shortcuts. While you type in a field, plain keys such as Space write text and don't control the music.",
            "On a trackpad you feel a small tap where a control reaches a stop or its end, and one for every five seconds while you move through a song. You can switch the taps off in Settings under General.",
        ], commands: [.allShortcuts, .help, .trackpadClicks]),
        Topic(id: "problems", title: "When something goes wrong", paragraphs: [
            "If a song from Apple Music doesn't start, SingBing tries twice more by itself. If that doesn't help, it says why, and the queue stays as it is. Choose Try again when you want another go.",
            "The error log in the Help menu keeps what went wrong on this Mac, without the names of your songs. Nothing is sent anywhere. You can copy it to show it to someone.",
        ], commands: [.errorLog]),
    ]
}
