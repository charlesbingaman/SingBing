import AppKit
import Commands

/// Keys without Command, such as Space and Q, which no menu can have without taking them from text fields.
/// It also answers changed shortcuts that a menu doesn't show.
@MainActor final class Keys {
    private var monitors: [Any] = []
    init(_ app: AppModel) {
        monitors = [NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] event in
            MainActor.assumeIsolated { app.map { Self.answer(event, $0) } ?? false } ? nil : event
        }, NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak app] event in
            MainActor.assumeIsolated { app.map { Self.click(event, $0) } ?? false } ? nil : event
        }, NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak app] event in
            MainActor.assumeIsolated {
                guard let app, app.songView != nil, app.panel == nil || app.panel == .appearance, !PopMenu.shared.isOpen, let window = event.window, Self.isMain(window), BackSwipe.took(event, in: window) else { return }
                app.leaveSongView()
            }
            return event
        }, NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak app] event in
            MainActor.assumeIsolated { if let app, app.songView == .inside { app.stage.letGo(event) } }
            return event
        }].compactMap { $0 }
    }
    isolated deinit { monitors.forEach(NSEvent.removeMonitor) }

    private static func isMain(_ window: NSWindow) -> Bool { window.identifier?.rawValue.hasPrefix("main") == true }
    /// The two buttons at the side of many mice.
    private static func click(_ event: NSEvent, _ app: AppModel) -> Bool {
        guard let window = event.window, isMain(window), let command: AppCommand = [3: .goBack, 4: .goForward][event.buttonNumber], app.commandContext.isAvailable(command) else { return false }
        app.perform(command)
        return true
    }
    /// The mini player answers only keys for the music. The others belong to the page, which isn't there.
    static func isForMini(_ command: AppCommand) -> Bool { command.menu == .controls || command == .favorite }

    private static func answer(_ event: NSEvent, _ app: AppModel) -> Bool {
        if Tips.shared.takesEscape(event) { return true }
        // An open menu takes the keys itself.
        if PopMenu.shared.isOpen { return false }
        guard let window = event.window else { return false }
        if window.identifier?.rawValue.hasPrefix(Windows.mini.rawValue) == true { return press(event, app, isForMini) }
        guard isMain(window) else { return false }
        let isTyping = window.firstResponder is NSText
        // A dot or a fader of the equalizer that the keyboard is on.
        if app.panel == nil, let own = window.firstResponder as? TakesKeys, own.takes(event) { return false }
        // A number or a name that is being typed there is given up first.
        if event.keyCode == 53, isTyping, app.equalizerIsOpen, app.panel == nil { return false }
        // The search panel clears its text first.
        if event.keyCode == 53 { return app.panel == .search ? false : app.escape() }
        // A second key for search, unless somebody gave it to a command.
        if KeyPress(event) == KeyPress("f", .command), !AppCommand.allCases.contains(where: { app.key(of: $0) == KeyPress("f", .command) }) { app.perform(.commandSearch); return true }
        // The menu's own item for this has another key, so this one is answered here, also while somebody types.
        if let press = KeyPress(event), press == app.key(of: .fullScreen), !press.yieldsToTyping { app.perform(.fullScreen); return true }
        // Minus, equals and 0 in karaoke, and the keys that move the parts of a song.
        if !isTyping, app.panel == nil, app.stageIsOpen, app.songView == .karaoke || (ButtonFocus.count == 0 && !SliderFocus.isOn && !ListFocus.shared.isOn), app.stage.takes(event) { return true }
        // The arrow keys belong to the slider the keyboard is on.
        if SliderFocus.isOn, (123...126).contains(event.keyCode) { return false }
        // The card that the keyboard is on, while the cards are arranged.
        if !isTyping, app.panel == nil, app.cards.takes(event) { return true }
        // The queue and the playlists answer the arrow keys, Return and Escape themselves while the keyboard is in them.
        if !isTyping, app.panel == nil || app.panel == .appearance, !app.visualizerIsFull, app.songView == nil, !ListFocus.shared.isOn, pick(event, app) { return true }
        guard !isTyping, app.panel == nil || app.panel == .appearance || app.panel == .shortcuts else { return false }
        return press(event, app) { _ in true }
    }

    /// The command that has this key, if it can do something now.
    private static func press(_ event: NSEvent, _ app: AppModel, _ isMeant: (AppCommand) -> Bool) -> Bool {
        guard let press = KeyPress(event), press.yieldsToTyping else { return false }
        // Space and Return belong to the button the keyboard is on.
        if ButtonFocus.count > 0, event.keyCode == 49 || event.keyCode == 36 { return false }
        guard let command = AppCommand.allCases.first(where: { app.key(of: $0) == press }), isMeant(command), app.commandContext.isAvailable(command) else { return false }
        app.perform(command)
        return true
    }
}

extension Keys {
    /// Arrow keys, Return and Command+A in a list of songs, or among covers and names where there are no songs.
    /// The queue and the playlists have their own.
    private static func pick(_ event: NSEvent, _ app: AppModel) -> Bool {
        let picks = app.picks, tiles = app.tiles
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 125 where flags.subtracting(.shift).isEmpty: return picks.step(1, extends: flags == .shift) || flags.isEmpty && tiles.step(.down)
        case 126 where flags.subtracting(.shift).isEmpty: return picks.step(-1, extends: flags == .shift) || flags.isEmpty && tiles.step(.up)
        case 36 where flags.isEmpty && ButtonFocus.count == 0: return picks.play() || tiles.openCursor()
        case 36 where (flags == .command || flags == .option) && !picks.chosen.isEmpty:
            if flags == .command { app.playNext(picks.chosen) } else { app.playLast(picks.chosen) }
            return true
        case 123 where flags.isEmpty: return tiles.step(.left)
        case 124 where flags.isEmpty: return tiles.step(.right)
        case 0 where flags == .command: return picks.selectAll()
        default: return false
        }
    }
}

/// SwiftUI has a type of the same name.
typealias KeyPress = Commands.KeyPress

extension AppModel {
    /// Closes what lies on top, one thing at a time. What is dragged, a menu, and a name that is being typed come before this.
    func escape() -> Bool {
        if panel != nil, panel != .appearance { closePanel(); return true }
        // A card in the hand goes back first.
        if cards.isEditing { if cards.held != nil { cards.cancel() } else { cards.end() }; return true }
        // What is out of sight is left as it is.
        if songView == nil, !visualizerIsFull {
            if !picks.ids.isEmpty { picks.clear(); return true }
            if tiles.cursor != nil { tiles.clear(); return true }
        }
        if songView == .equalizer, equalizer.escape() { return true }
        if songView != nil { leaveSongView(); return true }
        if visualizerIsFull { closeVisualizer(); return true }
        if panel != nil { closePanel(); return true }
        return false
    }
}
