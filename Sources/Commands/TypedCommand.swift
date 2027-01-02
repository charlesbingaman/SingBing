import Foundation
import Shared

extension TypedCommand {
    /// What a text with a verb in front asks for, best reading first. Empty for plain text.
    static func readings(of text: String) -> [TypedCommand] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count > 1 else { return [] }
        let low = words.map(\.folded)
        // The person's own spelling, for names.
        func rest(_ from: Int, to end: Int? = nil) -> String? {
            let end = end ?? words.count
            return from < end ? words[from..<end].joined(separator: " ") : nil
        }

        switch low[0] {
        case "volume", "vol", "set":
            guard low[0] != "set" || low[1] == "volume", let last = low.last, low.dropFirst().dropLast().allSatisfy({ ["to", "at", "volume"].contains($0) }),
                  let number = wholeNumber(last.hasSuffix("%") ? String(last.dropLast()) : last) else { return [] }
            return [.volume(min(number, 100))]
        case "voice", "singer", "vocals":
            guard let last = low.last, low.dropFirst().dropLast().allSatisfy({ ["to", "at"].contains($0) }) else { return [] }
            if ["off", "gone", "out"].contains(last) { return [.voice(0)] }
            return wholeNumber(last.hasSuffix("%") ? String(last.dropLast()) : last).map { [.voice(min($0, 100))] } ?? []
        case "sleep":
            let skipped = low.dropFirst().drop { ["in", "after", "for", "timer"].contains($0) }
            return minutes(Array(skipped)).map { [.sleep(minutes: $0)] } ?? []
        case "skip", "jump", "seek", "go":
            guard low[1] == "to" else { return [] }
            if let seconds = time(Array(low.dropFirst(2)), needsColon: low[0] == "go") { return [.skip(to: seconds)] }
            return low[0] == "go" ? rest(2).map { [.goTo($0)] } ?? [] : []
        case "play":
            // "play next to me" can also be a song called Next to Me.
            if low[1] == "next" { return rest(2).map { [.playNext($0), .play(rest(1)!)] } ?? [] }
            return [.play(rest(1)!)]
        case "queue": return [.queue(rest(1)!)]
        case "add" where low.count > 4 && low.suffix(3) == ["to", "up", "next"]: return [.playNext(rest(1, to: words.count - 3)!)]
        case "add" where low.count > 3 && low.suffix(2) == ["to", "queue"]: return [.queue(rest(1, to: words.count - 2)!)]
        case "shuffle": return [.shuffle(rest(1)!)]
        case "output": return rest(low[1] == "to" ? 2 : 1).map { [.output($0)] } ?? []
        case "find", "search": return rest(low[1] == "for" ? 2 : 1).map { [.search($0)] } ?? []
        default: return []
        }
    }

    /// Digits only, so that no sign, exponent or huge number gets through.
    private static func wholeNumber(_ text: some StringProtocol) -> Int? {
        text.count <= 5 && !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) } ? Int(text) : nil
    }

    /// "30", "30 min", "30min", "1 hour", "an hour", "half an hour", "1:30". At most a day.
    private static func minutes(_ words: [String]) -> Int? {
        if words == ["half", "an", "hour"] { return 30 }
        if words == ["an", "hour"] { return 60 }
        guard let (number, unit) = amount(words) else { return nil }
        let total: Int
        if let colon = number.firstIndex(of: ":") {
            guard unit.isEmpty, let hours = wholeNumber(number[..<colon]), let rest = wholeNumber(number[number.index(after: colon)...]), rest < 60 else { return nil }
            total = hours * 60 + rest
        } else {
            guard let value = wholeNumber(number) else { return nil }
            switch unit {
            case "", "m", "min", "mins", "minute", "minutes": total = value
            case "h", "hr", "hrs", "hour", "hours": total = value * 60
            default: return nil
            }
        }
        return (1...1440).contains(total) ? total : nil
    }

    /// "1:30", "1:02:03", "90", "90 s", "2 min". Nil for anything else, which may be a name.
    private static func time(_ words: [String], needsColon: Bool) -> Double? {
        guard let (number, unit) = amount(words) else { return nil }
        if number.contains(":") {
            let parts = number.split(separator: ":", omittingEmptySubsequences: false).map { wholeNumber($0) }
            guard unit.isEmpty, parts.count <= 3, !parts.contains(nil), parts.dropFirst().allSatisfy({ $0! < 60 }) else { return nil }
            return Double(parts.reduce(0) { $0 * 60 + $1! })
        }
        guard let value = wholeNumber(number) else { return nil }
        switch unit {
        case "": return needsColon ? nil : Double(value)
        case "s", "sec", "secs", "second", "seconds": return Double(value)
        case "m", "min", "mins", "minute", "minutes": return Double(value * 60)
        default: return nil
        }
    }

    /// A number and its unit, written together or apart.
    private static func amount(_ words: [String]) -> (number: String, unit: String)? {
        let all = words.joined()
        guard !words.isEmpty, words.count <= 2, let first = all.utf8.first, (48...57).contains(first) else { return nil }
        let number = all.prefix { $0 == ":" || ("0"..."9").contains($0) }
        return (String(number), String(all[number.endIndex...]))
    }
}
