import Foundation

/// Text from tags and servers, made safe to store and show.
public enum SafeText {
    /// One line: control characters, line breaks and direction overrides are gone, spaces are single.
    /// Nil when nothing readable is left.
    public static func line(_ text: String?, limit: Int = 500) -> String? {
        guard let text else { return nil }
        var scalars = String.UnicodeScalarView()
        // Each letter can be several scalars, so read a little more than the limit, never everything.
        for scalar in text.unicodeScalars.prefix(limit * 8) {
            if scalar.properties.isWhitespace || isBreak(scalar) { scalars.append(" ") } else if isShown(scalar) { scalars.append(scalar) }
        }
        let words = String(scalars).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let cut = String(words.prefix(limit)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    /// Several lines, such as lyrics or an album note. Line breaks stay.
    public static func block(_ text: String?, limit: Int = 50_000) -> String? {
        guard let text else { return nil }
        var scalars = String.UnicodeScalarView()
        var previousWasReturn = false
        for scalar in text.unicodeScalars.prefix(limit * 8) {
            if scalar == "\n" && previousWasReturn { previousWasReturn = false; continue }
            previousWasReturn = scalar == "\r"
            if isBreak(scalar) { scalars.append("\n") } else if scalar == "\t" { scalars.append(" ") } else if isShown(scalar) { scalars.append(scalar) }
        }
        let cut = String(String(scalars).prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return cut.isEmpty ? nil : cut
    }

    private static func isBreak(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x0D, 0x0B, 0x0C, 0x85, 0x2028, 0x2029: true
        default: false
        }
    }

    private static func isShown(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0xFFF9...0xFFFB: false // direction overrides, markers
        default: scalar.properties.generalCategory != .control
        }
    }
}
