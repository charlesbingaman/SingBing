import Foundation
import Shared
import SongParts

/// The words of a song in the order in which they light up: its lines, and the long pauses between them.
struct WordRows: Equatable {
    struct Row: Identifiable, Equatable {
        let id: Int
        /// Nil for a pause.
        let text: String?
        let start: Double, end: Double
        /// When its last word is sung, as far as that is known.
        var sung: Double
        /// When each word is sung, if somebody knows.
        var words: [Word] = []
        /// Somebody listened, and didn't understand enough of this line. It lights up as a whole, because a wrong word is worse than none.
        var isWhole = false

        /// From here on all of it is lit.
        var lastLight: Double { isWhole ? start + Self.whole : words.last.map { $0.start + min(max($0.end - $0.start, 0.08), 1.5) } ?? max(sung, start + 0.3) }
        private static let whole = 0.25
        /// How many of its letters are lit at a place in the song. The last one is lit in part.
        func lit(at seconds: Double) -> Double {
            guard let text else { return 0 }
            if isWhole { return Double(text.count) * min(max((seconds - start) / Self.whole, 0), 1) }
            guard !words.isEmpty else { return Double(text.count) * min(max((seconds - start) / max(sung - start, 0.3), 0), 1) }
            var all = 0.0
            for word in words {
                // At least 80 milliseconds, and no longer than a second and a half.
                let part = min(max((seconds - word.start) / min(max(word.end - word.start, 0.08), 1.5), 0), 1)
                if part <= 0 { break }
                all = Double(word.first) + Double(word.count) * part
            }
            return all
        }
    }
    struct Word: Equatable { let first: Int, count: Int, start: Double, end: Double }
    /// What is lit, and how many of a pause's three dots are.
    struct Spot: Equatable { var now: Int?; var lit = 0; var isOver = false }

    private(set) var rows: [Row] = []
    /// A line lights up a little early, so that the eye is there when it is sung.
    static let lead = 0.12
    /// A longer silence is a row of its own.
    static let pause = 8.0
    /// How long the last line stays.
    static let after = 4.0

    /// - Parameter hasIntro: whether the time before the first line is a pause too.
    init?(_ lyrics: Lyrics?, hasIntro: Bool = false) {
        guard let lyrics, lyrics.isSynced else { return nil }
        let all = lyrics.lines, sung = all.indices.filter { !all[$0].text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = sung.first else { return nil }
        func add(_ text: String?, _ start: Double, _ end: Double, _ sung: Double = 0) { rows.append(Row(id: rows.count, text: text, start: start, end: end, sung: sung)) }
        if hasIntro { add(nil, -1, all[first].start!) }
        for (n, i) in sung.enumerated() {
            let start = all[i].start!, next = n + 1 < sung.count ? all[sung[n + 1]].start! : Double.infinity
            // An empty line says when the singing stops. Without one, a line lasts about as long as it takes to sing.
            let isMarked = i + 1 < all.count && !sung.contains(i + 1)
            let end = min(next, isMarked ? all[i + 1].start! : start + max(1.2, Double(all[i].text.count) * 0.11))
            let isLong = next.isFinite && next - end > Self.pause
            add(all[i].text, start, isLong || !next.isFinite ? end : next, end)
            if isLong { add(nil, end, next) }
        }
    }

    /// From what was heard. A line of which too little was understood lights up as a whole.
    init?(heard: SungWords, hasIntro: Bool = false) {
        let lines = heard.lines
        guard let first = lines.first else { return nil }
        if hasIntro { rows.append(Row(id: 0, text: nil, start: -1, end: first.start, sung: 0)) }
        for (n, line) in lines.enumerated() {
            let next = n + 1 < lines.count ? lines[n + 1].start : .infinity, end = max(min(line.end, next), line.start), isLong = next.isFinite && next - end > Self.pause
            rows.append(Row(line, id: rows.count, end: isLong || !next.isFinite ? end : next, sung: end))
            if isLong { rows.append(Row(id: rows.count, text: nil, start: end, end: next, sung: 0)) }
        }
    }

    func spot(at seconds: Double) -> Spot {
        guard let now = rows.lastIndex(where: { $0.start - Self.lead <= seconds }) else { return Spot() }
        let row = rows[now], lit = row.text == nil ? min(max(3 - Int((row.end - Self.lead - seconds).rounded(.up)) + 1, 0), 3) : 0
        return Spot(now: now, lit: lit, isOver: now == rows.count - 1 && seconds > row.end + Self.after)
    }
    /// When the next thing changes.
    func next(after seconds: Double) -> Double? {
        var times = rows.map { $0.start - Self.lead }
        for row in rows where row.text == nil { times += (1...3).map { row.end - Self.lead - Double($0) }.filter { $0 > row.start } }
        if let last = rows.last { times.append(last.end + Self.after) }
        return times.filter { $0 > seconds + 0.001 }.min()
    }
}

extension WordRows.Row {
    init(_ line: SungWords.Line, id: Int, end: Double, sung: Double) {
        self.init(id: id, text: line.text, start: line.start, end: end, sung: sung)
        isWhole = !line.isHeard
        guard line.isHeard else { return }
        var at = 0
        for word in line.words { words.append(.init(first: at, count: word.text.count, start: word.start, end: word.end)); at += word.text.count + 1 }
    }
}
