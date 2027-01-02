// Every command of the app, what typed text means, and the help that explains it all.
// Logic only: the app performs what `CommandMatch.action` names.
import Foundation

/// What typed text asks for.
public enum TypedCommand: Hashable, Sendable {
    case app(AppCommand)
    /// 0 to 100.
    case volume(Int)
    /// How much of the singer is left in karaoke, 0 to 100.
    case voice(Int)
    case sleep(minutes: Int)
    /// Seconds from the start of the song.
    case skip(to: Double)
    case play(String)
    /// Before the other added songs.
    case playNext(String)
    /// After the other added songs.
    case queue(String)
    case shuffle(String)
    /// An album, artist, genre, composer or playlist.
    case goTo(String)
    /// A speaker or headphones, as the person typed it.
    case output(String)
    /// Look in the library.
    case search(String)
}

public struct CommandMatch: Identifiable, Hashable, Sendable {
    public var id: TypedCommand { action }
    public var action: TypedCommand
    public var title: String
    /// One line below the title.
    public var detail: String
    public var key: KeyPress?
    /// False for a command that makes no sense now, such as Next Song without a song. Shown dimmed.
    public var isAvailable = true
    public var isActive = false
}
