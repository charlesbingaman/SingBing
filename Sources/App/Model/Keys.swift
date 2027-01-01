import AppKit
import Commands

/// Keys without Command, such as Space and Q, which no menu can have without taking them from text fields.
/// It also answers changed shortcuts that a menu doesn't show.
@MainActor final class Keys {
    private var monitor: Any?
    init(_ app: AppModel) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] event in
            MainActor.assumeIsolated { app.map { Self.answer(event, $0) } ?? false } ? nil : event
        }
    }
    isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    private static func answer(_ event: NSEvent, _ app: AppModel) -> Bool {
        guard let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true else { return false }
        let isTyping = window.firstResponder is NSText
        // The search panel clears its text first.
        if event.keyCode == 53 { return app.panel == .search ? false : app.escape() }
        // A second key for search, unless somebody gave it to a command.
        if KeyPress(event) == KeyPress("f", .command), !AppCommand.allCases.contains(where: { app.key(of: $0) == KeyPress("f", .command) }) { app.perform(.commandSearch); return true }
        // The menu's own item for this has another key, so this one is answered here, also while somebody types.
        if let press = KeyPress(event), press == app.key(of: .fullScreen), !press.yieldsToTyping { app.perform(.fullScreen); return true }
        guard !isTyping, app.panel == nil || app.panel == .appearance || app.panel == .shortcuts, let press = KeyPress(event), press.yieldsToTyping else { return false }
        // Space and Return belong to the button the keyboard is on.
        if ButtonFocus.count > 0, event.keyCode == 49 || event.keyCode == 36 { return false }
        guard let command = AppCommand.allCases.first(where: { app.key(of: $0) == press }), app.commandContext.isAvailable(command) else { return false }
        app.perform(command)
        return true
    }
}

/// SwiftUI has a type of the same name.
typealias KeyPress = Commands.KeyPress

extension AppModel {
    /// Closes what lies on top, one thing at a time.
    func escape() -> Bool {
        if panel != nil { panel = nil; return true }
        if visualizerIsFull { visualizerIsFull = false; return true }
        return false
    }
}
