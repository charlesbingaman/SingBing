import Foundation

/// How a song is cut up: each slot is split with a margin of sound on both sides, which is thrown away again except for a short join.
public struct Pieces: Sendable {
    public let count: Int, step: Int, margin: Int, join: Int, total: Int
    public init(total: Int, piece: Int, margin: Int, join: Int = 4410) {
        (self.total, self.margin, self.join) = (total, margin, join)
        step = piece - 2 * margin
        count = max(1, (total + step - 1) / step)
    }
    public func slot(at frame: Int) -> Int { min(max(frame / step, 0), count - 1) }
    /// The sound for one slot, silence where the song has ended or not begun.
    public func sound(_ slot: Int, of song: SongSound, piece: Int) -> StereoSound {
        let start = slot * step - margin
        func cut(_ all: [Float]) -> [Float] {
            var out = [Float](repeating: 0, count: piece)
            let from = max(0, start), to = min(all.count, start + piece)
            if from < to { out.withUnsafeMutableBufferPointer { o in all.withUnsafeBufferPointer { a in o.baseAddress!.advanced(by: from - start).update(from: a.baseAddress! + from, count: to - from) } } }
            return out
        }
        return (cut(song.left), cut(song.right))
    }
    /// From where the song is playing to its end, then the part before.
    public func order(from frame: Int) -> [Int] { let s = slot(at: frame); return Array(s..<count) + Array(0..<s) }
}
