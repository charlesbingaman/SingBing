import Foundation
import MusicLibrary

/// A short line at the bottom of the window, with at most one thing to do about it. A problem can also be looked into.
struct Notice: Equatable, Identifiable {
    struct Action { let title: String; let run: @MainActor () -> Void }
    /// A new number each time, so that the same words said twice are two notices.
    let id: Int
    let text: String
    var action: Action?
    /// For a problem: where more can be read about it.
    var more: Action?
    /// Something went wrong. It gets the warning sign.
    var isProblem = false
    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id && a.text == b.text }
}

/// A change that Command+Z takes back, under the name it has in the menu.
struct UndoStep {
    enum What {
        case queue, playlist(PlaylistSnapshot)
        /// A playlist that is new. Undo takes it away again.
        case made(PlaylistID)
        case sort(PlaylistID, PlaylistSort, isDescending: Bool)
        case look(Choices, isReset: Bool)
    }
    var name: String
    let what: What

    /// The change in the middle of a sentence, such as "adding 6 songs to Up Next". Names of albums and playlists stay as they are.
    var said: String {
        if case .look(_, let isReset) = what {
            if name == "Restore Original Layout" { return "restoring the original layout" }
            // A card that was moved, sized, added or removed.
            let words = name.split(separator: " ", maxSplits: 1).map(String.init), verbs = ["Move": "moving", "Resize": "resizing", "Add": "adding", "Remove": "removing"]
            if words.count == 2, let verb = verbs[words[0]], Card.allCases.contains(where: { $0.title == words[1] }) { return verb + " " + words[1] }
            return isReset ? "the reset of the look" : "the change to the look"
        }
        if case .made = what { return "the new playlist" + name.dropFirst("New Playlist".count) }
        let known = ["Skip Ahead": "skipping ahead", "Go Back in the Queue": "going back in the queue", "Rename Playlist": "renaming the playlist",
                     "Change to the Queue": "the change to the queue", "Change to the Playlist": "the change to the playlist",
                     "Shuffle Off": "turning shuffle off", "Play Songs": "playing songs"]
        if let words = known[name] { return words }
        let verbs = ["Play": "playing", "Add": "adding", "Move": "moving", "Remove": "removing", "Delete": "deleting", "Clear": "clearing", "Sort": "sorting", "Shuffle": "shuffling"]
        let parts = name.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let verb = verbs[String(parts[0])] else { return "the last change" }
        var rest = String(parts[1])
        if verb == "shuffling" { return rest == "Spaced" ? "the spaced shuffle" : "shuffling " + rest.lowercased() }
        // Only what the app itself wrote there: "Song", "Songs" and "6 Songs".
        if let own = rest.firstMatch(of: /^(?:([0-9][0-9.,\u{00A0}\u{202F}]*) )?Songs?(?= |$)/) {
            let isOne = own.1 == nil && own.0 == "Song"
            rest.replaceSubrange(own.range, with: isOne ? "a song" : own.0.lowercased())
            if rest.hasSuffix(" Now") { rest.removeLast(4) }
        }
        return verb + " " + rest
    }
}

extension String {
    /// Short enough for a menu or a notice.
    var shortened: String { count > 40 ? prefix(39).trimmingCharacters(in: .whitespaces) + "…" : self }
}
