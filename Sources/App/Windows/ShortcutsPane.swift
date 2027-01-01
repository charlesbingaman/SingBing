import AppKit
import Commands
import struct Commands.KeyPress
import SwiftUI

extension Choices {
    /// The key a command has now: the person's own, or the one it came with.
    func key(for command: AppCommand) -> KeyPress? { 
        if let own = keys[command] { return own }
        // Command 1 to 3 follow the order of the top bar.
        let page: Page? = switch command { case .showLibrary: .library; case .showPlaylists: .playlists; case .showNowPlaying: .nowPlaying; default: nil }
        guard let page, let at = pageOrder.firstIndex(of: page) else { return command.defaultKey }
        return KeyPress(.character(String(at + 1)), .command)
    }

    /// Gives a command another key, or none. A command that had the key before loses it.
    mutating func setKey(_ key: KeyPress?, for command: AppCommand) {
        if let key { for other in AppCommand.allCases where other != command && self.key(for: other) == key { put(nil, other) } }
        put(key, command)
    }
    private mutating func put(_ key: KeyPress?, _ command: AppCommand) {
        if key == command.defaultKey { keys.removeValue(forKey: command) } else { keys.updateValue(key, forKey: command) }
    }
}

extension KeyPress {
    /// Nil for keys that can't be used, such as a function key or a modifier by itself.
    init?(_ event: NSEvent) {
        let key: Key
        switch event.keyCode {
        case 49: key = .space
        case 123: key = .left
        case 124: key = .right
        case 125: key = .down
        case 126: key = .up
        case 36, 76: key = .enter
        case 48: key = .tab
        case 51: key = .delete
        default:
            guard let text = event.characters(byApplyingModifiers: [])?.lowercased(), let scalar = text.unicodeScalars.first, text.count == 1,
                  scalar.value > 32, scalar.value != 127, !(0xF700...0xF8FF).contains(scalar.value) else { return nil }
            key = .character(text)
        }
        var modifiers: Modifiers = []
        for (flag, one) in [(NSEvent.ModifierFlags.command, Modifiers.command), (.shift, .shift), (.option, .option), (.control, .control)]
        where event.modifierFlags.contains(flag) { modifiers.insert(one) }
        self.init(key, modifiers)
    }
}

struct ShortcutsPane: View {
    @Binding var choices: Choices
    @State private var text = ""
    @State private var recording: AppCommand?
    @State private var note: String?
    @State private var monitor: Any?

    /// Keys that macOS or every Mac app uses for something else.
    private static let taken: [KeyPress: String] = [
        KeyPress("q", .command): "quits SingBing", KeyPress("w", .command): "closes the window", KeyPress("h", .command): "hides SingBing",
        KeyPress("m", .command): "puts the window in the Dock", KeyPress(.tab, .command): "switches between apps",
        KeyPress(.space, .command): "opens Spotlight", KeyPress("c", .command): "copies", KeyPress("v", .command): "pastes",
        KeyPress("x", .command): "cuts", KeyPress("a", .command): "selects everything", KeyPress(.tab): "moves between controls",
    ]

    var body: some View {
        SwiftUI.Section {
            TextField("Find a command", text: $text, prompt: Text("Name or key"))
            if let note { Text(note).foregroundStyle(.secondary) }
        } footer: { Text("Click a key, then press the new one. Esc leaves it as it was, and the cross takes the key away.") }
        ForEach(CommandMenu.allCases, id: \.self) { menu in
            let commands = AppCommand.allCases.filter { $0.menu == menu && matches($0) }
            if !commands.isEmpty {
                SwiftUI.Section(menu.rawValue) { ForEach(commands) { row($0) } }
            }
        }
        DefaultsRow(isDefault: choices.keys.isEmpty) { stop(); note = nil; choices.keys = [:] }
            .onDisappear { stop() }
    }

    private func row(_ command: AppCommand) -> some View {
        let key = choices.key(for: command)
        return LabeledContent {
            HStack {
                if choices.keys[command] != nil {
                    Button("Restore the key it came with", systemImage: "arrow.uturn.backward") { stop(); set(command.defaultKey, command) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).help("Restore the key it came with")
                }
                Button(recording == command ? "Press a key" : key?.symbol ?? "None") { recording == command ? stop() : record(command) }
                    .monospacedDigit()
                    .accessibilityLabel("Key for \(command.title)")
                    .accessibilityValue(recording == command ? "Waiting for a key" : key?.symbol ?? "None")
                Button("Take the key away", systemImage: "xmark.circle") { stop(); set(nil, command) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary).disabled(key == nil).help("Take the key away")
            }
        } label: { Text(command.title); Text(command.explanation) }
    }

    private func matches(_ command: AppCommand) -> Bool {
        text.isEmpty || command.title.localizedStandardContains(text) || command.searchWords.localizedStandardContains(text)
            || choices.key(for: command)?.symbol.localizedStandardContains(text) == true
    }

    private func record(_ command: AppCommand) {
        stop()
        note = nil
        recording = command
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { take(event, for: command) }
            return nil
        }
    }

    private func take(_ event: NSEvent, for command: AppCommand) {
        // Esc.
        if event.keyCode == 53 { return stop() }
        guard let key = KeyPress(event) else { note = "That key can't be used."; return }
        if let use = Self.taken[key] { note = "\(key.symbol) \(use), so it can't be used here."; return }
        stop()
        set(key, command)
    }

    private func set(_ key: KeyPress?, _ command: AppCommand) {
        let loser = key.flatMap { key in AppCommand.allCases.first { $0 != command && choices.key(for: $0) == key } }
        choices.setKey(key, for: command)
        note = loser.map { "“\($0.title)” had \(key?.symbol ?? "") before and has no key now." }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        (monitor, recording) = (nil, nil)
    }
}
