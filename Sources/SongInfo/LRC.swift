import Foundation
import Shared

/// Lyrics with times: "[01:02.50] words".
enum LRC {
    static let maxLines = 2_000

    static func lines(_ text: String) -> [Lyrics.Line] {
        var offset = 0.0
        var found: [(start: Double, text: String)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw[...].drop { $0 == " " }
            var starts: [Double] = []
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<end]
                if let time = seconds(tag) {
                    starts.append(time)
                } else if starts.isEmpty, tag.contains(":") {
                    // Such as [ar:...]. A positive offset makes the words come earlier.
                    if tag.lowercased().hasPrefix("offset:"), let value = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)), abs(value) < 60_000 { offset = value / 1000 }
                } else { break }
                rest = rest[rest.index(after: end)...]
            }
            guard !starts.isEmpty else { continue }
            // Times of single words, "<01:02.50>", are not used yet.
            let words = SafeText.line(String(rest).replacing(/<\d+:\d+(?:\.\d+)?>/, with: "")) ?? ""
            for start in starts where found.count < maxLines { found.append((start, words)) }
        }
        return found.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map { Lyrics.Line(start: max(0, $0.element.start - offset), text: $0.element.text) }
    }

    private static func seconds(_ tag: Substring) -> Double? {
        guard let match = tag.wholeMatch(of: /(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?/), let minutes = Double(match.1), let seconds = Double(match.2), seconds < 60 else { return nil }
        let fraction = match.3.flatMap { Double("0." + $0) } ?? 0
        return minutes * 60 + seconds + fraction
    }
}
