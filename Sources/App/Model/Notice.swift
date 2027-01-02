import Foundation
import MusicLibrary

/// A short line at the bottom of the window, with at most one thing to do about it.
struct Notice: Equatable, Identifiable {
    struct Action { let title: String; let run: @MainActor () -> Void }
    /// A new number each time, so that the same words said twice are two notices.
    let id: Int
    let text: String
    var action: Action?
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
}

extension String {
    /// Short enough for a menu or a notice.
    var shortened: String { count > 40 ? prefix(39).trimmingCharacters(in: .whitespaces) + "…" : self }
}
