import Foundation
import Shared

/// What searching and sorting need on top of `String.folded`.
enum Folding {
    private static let silent: Set<Character> = ["ʽ", "ʾ", "ʿ", "‛", "′"]
    private static let spelled: [Character: String] = ["ø": "o", "æ": "ae", "œ": "oe", "ß": "ss", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ı": "i"]

    static func fold(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x27 && $0 != 0x60 }) { return text.lowercased() }
        let base = text.folded.lowercased()
        var out = ""
        for c in base where !silent.contains(c) { if let s = spelled[c] { out += s } else { out.append(c) } }
        return out
    }

    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// What goes into the search index. "AB/CD" can also be found as "abcd".
    static func indexed(_ texts: String?...) -> String {
        var out: [String] = []
        for case let text? in texts {
            for chunk in fold(text).split(whereSeparator: \.isWhitespace) {
                let parts = chunk.split { !$0.isLetter && !$0.isNumber }
                out += parts.map(String.init)
                if parts.count > 1 { out.append(parts.joined()) }
            }
        }
        return out.joined(separator: " ")
    }

    /// A full-text query in which every word may be the start of a longer one. Nil when nothing can be searched.
    static func query(_ text: String) -> String? {
        let words = words(text).prefix(12)
        return words.isEmpty ? nil : words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// For comparing two names. Falls back to the text itself when only symbols are left.
    static func key(_ text: String) -> String {
        let joined = words(text).joined(separator: " ")
        return joined.isEmpty ? text.lowercased() : joined
    }

    /// Sorts without the article, and numbers by their value.
    static func sortKey(_ text: String) -> String {
        var words = words(text)
        if words.count > 1, ["the", "a", "an"].contains(words[0]) { words.removeFirst() }
        if words.isEmpty { return "~" + text.lowercased() }
        return words.map { w in
            w.count < 8 && w.allSatisfy { ("0"..."9").contains($0) } ? String(repeating: "0", count: 8 - w.count) + w : w
        }.joined(separator: " ")
    }

    static func section(ofSortKey key: String) -> String {
        guard let first = key.first, ("a"..."z").contains(first) else { return "#" }
        return first.uppercased()
    }
}
