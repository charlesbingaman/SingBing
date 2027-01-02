import Foundation
import Shared

/// What is sung, and when.
public struct SungWords: Codable, Sendable, Equatable {
    public struct Word: Codable, Sendable, Equatable {
        public var text: String, start: Double, end: Double
        /// 1 if it was heard, less if its time is only an estimate.
        public var sure: Double
        public init(text: String, start: Double, end: Double, sure: Double) { (self.text, self.start, self.end, self.sure) = (text, start, end, sure) }
    }
    public struct Line: Codable, Sendable, Equatable, Identifiable {
        public var words: [Word]
        public init(words: [Word]) { self.words = words }
        public var id: Double { start }
        public var start: Double { words.first?.start ?? 0 }
        public var end: Double { words.last?.end ?? 0 }
        public var text: String { words.map(\.text).joined(separator: " ") }
        /// Most of its words were really heard. Otherwise their times are only shared out, and can be seconds away from the voice.
        public var isHeard: Bool { words.count { $0.sure >= 1 } * 2 >= words.count }
    }
    public var lines: [Line]

    /// Cut where the singer breathes, and before a line grows too long to read from across a room.
    public init(heard words: [Word]) {
        lines = []
        var now: [Word] = []
        for w in words {
            if let last = now.last {
                let letters = now.reduce(0) { $0 + $1.text.count + 1 } + w.text.count, pause = w.start - last.end
                if pause > 0.75 || (letters > 22 && (pause > 0.22 || last.text.last.map { ",.?!".contains($0) } == true)) || letters > 38 { lines.append(.init(words: now)); now = [] }
            }
            now.append(w)
        }
        if !now.isEmpty { lines.append(.init(words: now)) }
    }
}

extension SungWords {
    /// SungWords from LRCLIB, whose lines have a time each. Inside a line the words share the time in which somebody sings.
    /// `sung` tells whether the singer is heard at a second; without it, a line lasts as long as it usually takes to sing.
    public init?(_ lyrics: Lyrics, length: Double, sung: ((Double) -> Bool)? = nil) {
        guard lyrics.isSynced else { return nil }
        let all = lyrics.lines.map { ($0.start!, $0.text.split(separator: " ").map(String.init)) }
        lines = []
        for (i, (start, parts)) in all.enumerated() where !parts.isEmpty {
            let next = i + 1 < all.count ? all[i + 1].0 : length, letters = Double(parts.reduce(0) { $0 + $1.count + 1 })
            guard next > start else { continue }
            var begin = start, end = min(next, start + max(1.2, letters * 0.11))
            if let sung {
                let steps = stride(from: start - 0.2, to: min(next, start + 14), by: 0.05).filter(sung)
                if let a = steps.first, let b = steps.last, b - a > 0.3 { begin = max(0, min(a, start + 1)); end = min(next, b + 0.05) }
            }
            lines.append(.init(words: Self.share(parts, from: begin, to: max(end, begin + 0.3), sure: 0.5)))
        }
        guard !lines.isEmpty else { return nil }
    }

    private static func share(_ parts: [String], from: Double, to: Double, sure: Double) -> [Word] {
        let all = Double(parts.reduce(0) { $0 + $1.count + 1 })
        var at = from
        return parts.map { p in let d = (to - from) * Double(p.count + 1) / all; defer { at += d }; return Word(text: p, start: at, end: at + d, sure: sure) }
    }

    static func plain(_ s: String) -> [Character] { Array(s.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter { $0.isLetter || $0.isNumber }) }
    /// 1 for the same word, less for one that sounds or is written nearly the same.
    static func alike(_ a: [Character], _ b: [Character]) -> Double {
        if a == b { return a.isEmpty ? 0 : 1 }
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]; row[0] = i
            for j in 1...b.count { let up = row[j]; row[j] = min(up + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1)); corner = up }
        }
        let same = 1 - Double(row[b.count]) / Double(max(a.count, b.count))
        return same >= 0.6 ? same : 0
    }

    /// The written words with the times of the heard ones: the best pairing in order, where a pair may not lie further apart than `reach` seconds.
    private func pairs(_ heard: [Word], reach: Double, shift: Double) -> [Int?] {
        let mine = lines.enumerated().flatMap { i, l in l.words.map { (Self.plain($0.text), l.start + shift - reach, l.end + shift + reach) } }, theirs = heard.map { Self.plain($0.text) }
        let n = mine.count, m = theirs.count
        guard n > 0, m > 0 else { return .init(repeating: nil, count: n) }
        var best = [Float](repeating: 0, count: (n + 1) * (m + 1))
        func score(_ i: Int, _ j: Int) -> Float {
            guard heard[j].start >= mine[i].1, heard[j].start <= mine[i].2 else { return 0 }
            return Float(Self.alike(mine[i].0, theirs[j]))
        }
        for i in 1...n { for j in 1...m {
            best[i * (m + 1) + j] = max(best[(i - 1) * (m + 1) + j], best[i * (m + 1) + j - 1], best[(i - 1) * (m + 1) + j - 1] + score(i - 1, j - 1))
        } }
        var out = [Int?](repeating: nil, count: n), i = n, j = m
        while i > 0, j > 0 {
            let here = best[i * (m + 1) + j]
            if here == best[(i - 1) * (m + 1) + j] { i -= 1 } else if here == best[i * (m + 1) + j - 1] { j -= 1 } else { i -= 1; j -= 1; out[i] = j }
        }
        return out
    }

    /// Each word at the moment when it is sung. `share` says how many of the words were really heard, and `shift` how far the written times were off.
    public func timed(by heard: [Word]) -> (words: SungWords, share: Double, shift: Double) {
        // Another release of the song may start a little earlier or later, so that is found first.
        let flat = lines.flatMap(\.words), first = pairs(heard, reach: 4, shift: 0)
        let off = zip(flat, first).compactMap { w, j in j.map { heard[$0].start - w.start } }.sorted()
        let shift = off.count >= 8 ? off[off.count / 2] : 0, found = pairs(heard, reach: 1.5, shift: shift)
        var out = self, k = 0
        for l in lines.indices {
            let words = lines[l].words, mine = Array(found[k..<k + words.count])
            k += words.count
            var new = words.map { Word(text: $0.text, start: $0.start + shift, end: $0.end + shift, sure: $0.sure) }
            for (i, j) in mine.enumerated() { if let j { new[i].start = heard[j].start; new[i].end = max(heard[j].end, heard[j].start + 0.08); new[i].sure = 1 } }
            // SungWords that were not heard share the time between their neighbours that were.
            var i = 0
            while i < new.count {
                guard mine[i] == nil else { i += 1; continue }
                var e = i; while e < new.count, mine[e] == nil { e += 1 }
                if i > 0 || e < new.count {
                    let parts = new[i..<e].map(\.text), usual = Double(parts.reduce(0) { $0 + $1.count + 1 }) * 0.08
                    let from = i > 0 ? new[i - 1].end : min(new[i].start, new[e].start - 0.1), to = e < new.count ? new[e].start : max(from + 0.2, min(from + usual, new[e - 1].end))
                    let begin = i > 0 ? from : max(from, to - usual)
                    new.replaceSubrange(i..<e, with: Self.share(parts, from: begin, to: max(to, begin + 0.05), sure: 0.5))
                }
                i = e
            }
            out.lines[l].words = new
        }
        // Lines stay in order even where a word was misheard.
        for l in out.lines.indices.dropFirst() where out.lines[l].start < out.lines[l - 1].start { out.lines[l] = lines[l]; for w in out.lines[l].words.indices { out.lines[l].words[w].start += shift; out.lines[l].words[w].end += shift } }
        return (out, Double(found.count { $0 != nil }) / Double(max(1, found.count)), shift)
    }

    /// SungWords without any times get them from what was heard, if enough of it was understood.
    public static func timed(plain lyrics: Lyrics, by heard: [Word], length: Double) -> SungWords? {
        let parts = lyrics.lines.map { $0.text.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
        guard !parts.isEmpty, heard.count > 5 else { return nil }
        var loose = SungWords(heard: [])
        loose.lines = parts.map { .init(words: $0.map { Word(text: $0, start: 0, end: length, sure: 0) }) }
        let found = loose.pairs(heard, reach: 0, shift: 0)
        guard Double(found.count { $0 != nil }) > 0.5 * Double(found.count) else { return nil }
        // Every line needs a place. One that wasn't heard goes between its neighbours.
        var k = 0, starts = [Double?]()
        for p in parts { starts.append(found[k..<k + p.count].compactMap { $0 }.first.map { heard[$0].start }); k += p.count }
        for i in starts.indices where starts[i] == nil {
            let before = i > 0 ? starts[i - 1]! : 0, later = starts[(i + 1)...].firstIndex { $0 != nil }
            starts[i] = later.map { before + (starts[$0]! - before) / Double($0 - i + 1) } ?? min(length, before + 3)
        }
        return SungWords(Lyrics(lines: zip(starts, lyrics.lines.filter { !$0.text.split(separator: " ").isEmpty }).map { .init(start: $0, text: $1.text) }, source: lyrics.source), length: length)?.timed(by: heard).words
    }
}
