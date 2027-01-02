import AppKit
import Commands
import LivingColor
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
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @FocusState private var isTyping: Bool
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
        VStack(alignment: .leading, spacing: DS.Space.s) {
            TextField("Find a command", text: $text, prompt: Text("Name or key").foregroundStyle(DS.Ink.tertiary))
                .focused($isTyping).ownField($text, focus: $isTyping, symbol: "magnifyingglass")
            Text("Click a key, then press the new one. Esc leaves it as it was, and the cross takes the key away.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.horizontal, DS.Space.n)
            if let note { Text(note).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).padding(.horizontal, DS.Space.n) }
        }
        let found = AppCommand.allCases.filter(matches)
        ForEach(CommandMenu.allCases, id: \.self) { menu in
            let commands = found.filter { $0.menu == menu }
            if !commands.isEmpty { WindowCard(title: menu.rawValue) { ForEach(commands) { row($0) } } }
        }
        if found.isEmpty { Text("Nothing found for “\(text)”").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1).padding(.horizontal, DS.Space.n) }
        DefaultsRow(isDefault: choices.keys.isEmpty) { stop(); note = nil; choices.keys = [:] }
            .onDisappear { stop() }
    }

    private func row(_ command: AppCommand) -> some View {
        let key = choices.key(for: command), isWaiting = recording == command
        return WindowRow(title: command.title, detail: command.explanation) {
            HStack(spacing: 0) {
                if choices.keys[command] != nil {
                    SymbolButton(title: "Restore the key it came with", symbol: "arrow.uturn.backward") { stop(); set(command.defaultKey, command) }
                }
                Button { isWaiting ? stop() : record(command) } label: {
                    Text(isWaiting ? "Press a key" : key?.symbol ?? "None").font(DS.Font.strong).foregroundStyle(isWaiting ? accentText : key == nil ? DS.Ink.tertiary : DS.Ink.primary)
                        .lineLimit(1).fixedSize().padding(.horizontal, DS.Space.n).frame(minWidth: WindowSize.key, minHeight: DS.Size.touch)
                }
                .buttonStyle(PressStyle(kind: .tonal, shape: AnyShape(Capsule(style: .circular))))
                .accessibilityLabel("Key for \(command.title)")
                .accessibilityValue(isWaiting ? "Waiting for a key" : key?.symbol ?? "None")
                SymbolButton(title: "Take the key away", symbol: "xmark.circle") { stop(); set(nil, command) }.disabled(key == nil)
            }.padding(.trailing, -DS.Space.s)
        }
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
