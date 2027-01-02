import Foundation
import Shared

/// Finds what somebody means with the text typed into Command+K. Cheap to make: the words are prepared once for the app.
public struct CommandSearch: Sendable {
    public var context: CommandContext
    /// Keys the person changed. A command set to nil has none.
    public var keys: [AppCommand: KeyPress?]

    public init(context: CommandContext = CommandContext(), keys: [AppCommand: KeyPress?] = [:]) {
        self.context = context
        self.keys = keys
    }

    /// The best first. Return runs the first one. Plain text always offers a library search,
    /// above commands that only resemble it. A ">" in front leaves only commands.
    public func results(for text: String) -> [CommandMatch] {
        var text = String(text.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)
        let commandsOnly = text.hasPrefix(">")
        if commandsOnly { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard !text.isEmpty else {
            return commandsOnly ? AppCommand.allCases.map(match).filter(\.isAvailable) : suggestions
        }

        var found: [(score: Double, match: CommandMatch)] = commands(for: text)
        if commandsOnly { return found.map(\.match) }
        found = Array(found.prefix(8))

        let readings = TypedCommand.readings(of: text)
        // The typed number says it better than the fixed timers do.
        if case .sleep = readings.first { found.removeAll { [.app(.sleep15), .app(.sleep30), .app(.sleep60)].contains($0.match.action) } }
        for (place, reading) in readings.enumerated() { found.append((1.5 - Double(place) / 10, match(reading))) }
        if !readings.contains(where: { if case .search = $0 { true } else { false } }) {
            found.append((0.8, match(.search(text))))
        }
        return found.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element.match)
    }

    /// For an empty field: what is useful at this moment.
    private var suggestions: [CommandMatch] {
        let wanted: [AppCommand] = if !context.hasFolder {
            [.chooseFolder, .settings, .help, .allShortcuts]
        } else if context.hasSong {
            [.playPause, .next, .favorite, .addToPlaylist, .goToAlbum, .showNowPlaying,
             context.active.isDisjoint(with: [.shuffleSongs, .shuffleAlbums, .shuffleSpaced]) ? .shuffleSongs : .shuffleOff,
             context.isAvailable(.sleepOff) ? .sleepOff : .sleep30, .toggleQueue]
        } else {
            [.playPause, .showLibrary, .showPlaylists, .newPlaylist, .rescan, .toggleAppearance, .allShortcuts]
        }
        let pages: Set<AppCommand> = [.showLibrary, .showPlaylists, .showNowPlaying]
        return wanted.filter { context.isAvailable($0) && !(pages.contains($0) && context.isActive($0)) }.map(match)
    }

    // MARK: Results

    private func match(_ command: AppCommand) -> CommandMatch {
        CommandMatch(action: .app(command), title: context.title(of: command), detail: command.explanation,
                     key: keys[command] ?? command.defaultKey, isAvailable: context.isAvailable(command), isActive: context.isActive(command))
    }

    private func match(_ typed: TypedCommand) -> CommandMatch {
        let (title, detail, available): (String, String, Bool) = switch typed {
        case .app(let command): (context.title(of: command), command.explanation, context.isAvailable(command))
        case .volume(let value): ("Set Volume to \(value)", "From 0 to 100.", true)
        case .voice(let value): (value == 0 ? "Take the Voice Out" : "Turn the Voice to \(value)", "In Karaoke, from 0 to 100.", context.hasSong)
        case .sleep(let minutes): ("Sleep in \(Self.spoken(minutes: minutes))", "Stops the music then.", context.hasSong)
        case .skip(let seconds): ("Skip to \(Self.clock(seconds))", "In the playing song.", context.hasSong)
        case .play(let name): ("Play “\(name)”", "Plays the best match in your library.", context.hasFolder)
        case .playNext(let name): ("Add “\(name)” to Up Next", "Plays the best match right after this song.", context.hasFolder)
        case .queue(let name): ("Add “\(name)” to Queue", "Plays the best match after everything else.", context.hasFolder)
        case .shuffle(let name): ("Shuffle “\(name)”", "Plays the best match in random order.", context.hasFolder)
        case .goTo(let name): ("Go to “\(name)”", "Opens the album, artist, genre or playlist.", context.hasFolder)
        case .output(let name): ("Play Through “\(name)”", "Switches to that speaker or those headphones.", true)
        case .search(let text): ("Search for “\(text)”", "Looks through your library and Apple Music.", context.hasFolder)
        }
        return CommandMatch(action: typed, title: title, detail: detail, isAvailable: available)
    }

    private static func spoken(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let parts = [hours > 0 ? "\(hours) Hour\(hours == 1 ? "" : "s")" : nil, rest > 0 ? "\(rest) Minute\(rest == 1 ? "" : "s")" : nil]
        return parts.compactMap { $0 }.joined(separator: " ")
    }

    private static func clock(_ seconds: Double) -> String {
        let all = Int(seconds), (hours, minutes, rest) = (all / 3600, all / 60 % 60, all % 60)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return hours > 0 ? "\(hours):\(two(minutes)):\(two(rest))" : "\(minutes):\(two(rest))"
    }

    // MARK: Matching

    private struct Entry: Sendable {
        let command: AppCommand
        let title: [[UInt8]]
        let others: [[UInt8]]
    }

    private static let entries = AppCommand.allCases.map { command in
        let title = words(command.title)
        return Entry(command: command, title: title, others: words(command.searchWords + " " + command.menu.rawValue).filter { !title.contains($0) })
    }

    /// Words that carry no meaning in a command.
    private static let filler = Set(["the", "a", "an", "to", "of", "my", "this", "at", "in", "on", "and", "please"].map { Array($0.utf8) })

    /// Bytes compare much faster than letters do.
    private static func words(_ text: String) -> [[UInt8]] {
        let all = text.folded.split { !$0.isLetter && !$0.isNumber }.prefix(12).map { Array($0.utf8) }
        let useful = all.filter { !filler.contains($0) }
        return useful
    }

    private func commands(for text: String) -> [(score: Double, match: CommandMatch)] {
        let typed = Self.words(text)
        guard !typed.isEmpty else { return [] }
        return Self.entries.compactMap { entry -> (score: Double, match: CommandMatch)? in
            var score = Self.score(typed, title: entry.title, others: entry.others)
            // "Pause" and "Hide Queue" are names too, while they are what would happen.
            let shown = context.title(of: entry.command)
            if shown != entry.command.title {
                score = max(score, Self.score(typed, title: Self.words(shown), others: entry.title + entry.others))
            }
            guard score > 0 else { return nil }
            let match = match(entry.command)
            return (match.isAvailable ? score : score * 0.75, match)
        }.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)
    }

    /// Every typed word has to fit, in any order, or it is 0. Up to 2 for a command typed in full, 1 for exact words,
    /// less for beginnings of words, other names for it, and typos.
    private static func score(_ typed: [[UInt8]], title: [[UInt8]], others: [[UInt8]]) -> Double {
        var total = 0.0, allExact = true, used = Set<Int>()
        for word in typed {
            var best = 0.0
            var bestPlace: Int?
            for (place, name) in title.enumerated() {
                let fit = fit(word, name)
                if fit > best { (best, bestPlace) = (fit, place) }
            }
            if best < 1 {
                var isOther = false
                for other in others {
                    let fit = fit(word, other)
                    let value = fit == 1 ? 0.85 : fit * 0.7
                    if value > best { (best, bestPlace, isOther) = (value, nil, fit == 1) }
                }
                if !isOther { allExact = false }
            }
            guard best > 0 else { return 0 }
            if let bestPlace { used.insert(bestPlace) }
            total += best
        }
        let covered = Double(used.count) / Double(title.count)
        return total / Double(typed.count) * 0.9 + covered * 0.1 + (allExact && covered >= 0.6 ? 1 : 0)
    }

    /// 1 for the same word, 0.75 to 0.95 for its beginning, 0.5 for a typo, 0.45 for a typo in its beginning.
    private static func fit(_ typed: [UInt8], _ word: [UInt8]) -> Double {
        if typed == word { return 1 }
        if word.starts(with: typed) { return 0.75 + 0.2 * Double(typed.count) / Double(word.count) }
        guard typed.count >= 4, word.count >= 3, word.prefix(2).contains(typed[0]) else { return 0 }
        let allowed = typed.count >= 8 ? 2 : 1
        if abs(typed.count - word.count) <= allowed, isNear(typed, word[...], allowed) { return 0.5 }
        return word.count > typed.count && isNear(typed, word.prefix(typed.count), 1) ? 0.45 : 0
    }

    /// Whether at most `allowed` letters are wrong, missing, extra or swapped with their neighbor.
    private static func isNear(_ a: [UInt8], _ b: ArraySlice<UInt8>, _ allowed: Int) -> Bool {
        let b = Array(b)
        var older = [Int](), before = Array(0...b.count)
        for i in 1...a.count {
            var row = [i]
            row.reserveCapacity(b.count + 1)
            for j in 1...b.count {
                var cost = min(before[j] + 1, row[j - 1] + 1, before[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { cost = min(cost, older[j - 2] + 1) }
                row.append(cost)
            }
            if row.min()! > allowed { return false }
            (older, before) = (before, row)
        }
        return before[b.count] <= allowed
    }
}
