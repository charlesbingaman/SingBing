import Foundation

/// A key with its modifiers, as shown in menus and help and as stored in settings.
public struct KeyPress: Hashable, Codable, Sendable {
    public enum Key: Hashable, Codable, Sendable {
        /// The character without modifiers, in lower case: "k", ",", "/".
        case character(String)
        case space, left, right, up, down, enter, escape, tab, delete
    }
    public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let option = Modifiers(rawValue: 4)
        public static let control = Modifiers(rawValue: 8)
    }

    public var key: Key
    public var modifiers: Modifiers

    public init(_ key: Key, _ modifiers: Modifiers = []) { (self.key, self.modifiers) = (key, modifiers) }
    public init(_ character: Character, _ modifiers: Modifiers = []) { self.init(.character(character.lowercased()), modifiers) }

    /// Whether a text field with the cursor in it gets this key first: plain keys, arrows and the keys for editing text.
    public var yieldsToTyping: Bool {
        if modifiers.isDisjoint(with: [.command, .option, .control]) { return true }
        switch key {
        case .left, .right, .up, .down, .delete: return !modifiers.contains(.control)
        case .character(let c): return "acvxz".contains(c) && modifiers.subtracting(.shift) == .command
        default: return false
        }
    }

    /// In the order and with the signs the Mac's own menus use: "⌃⌥⇧⌘K".
    public var symbol: String {
        var out = ""
        for (one, sign) in [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")] where modifiers.contains(one) { out += sign }
        let name = switch key {
        case .character(let c): c.uppercased()
        case .space: "Space"
        case .left: "←"
        case .right: "→"
        case .up: "↑"
        case .down: "↓"
        case .enter: "↩"
        case .escape: "⎋"
        case .tab: "⇥"
        case .delete: "⌫"
        }
        return out + name
    }
}
