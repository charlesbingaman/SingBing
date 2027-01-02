import Foundation
import Synchronization

/// One song in memory: its four parts as far as they are ready, and what a picture can follow.
/// The numbers live in a file without a name, so macOS can put them away when memory is short, and nothing is left behind.
public final class SplitSong: @unchecked Sendable {
    public static let rate = Network.rate
    /// A sample of 1.0. Half of what fits, so that a part that is louder than the whole song isn't cut off.
    public static let full: Float = 16384
    /// The picture's own steps: 100 a second.
    public static let hop = 441, bands = 12
    /// Sound on both sides of a piece that helps the model and is thrown away.
    public static let margin = 44100

    public let frames: Int, pieces: Pieces, steps: Int
    /// Eight numbers for each frame: each part's left and right.
    public let parts: UnsafeMutablePointer<Int16>
    /// For each of the pieces, whether it is ready.
    public let done: UnsafeMutablePointer<Atomic<Bool>>
    /// For each step and part: loudness, then 12 bands.
    let looks: UnsafeMutablePointer<Float>
    private let map: UnsafeMutableRawPointer, length: Int
    private let doneCount = Atomic<Int>(0)

    public init(frames: Int, piece: Int) throws {
        guard frames > 0 else { throw PartsTrouble.unreadable }
        self.frames = frames
        steps = frames / Self.hop + 2
        pieces = Pieces(total: frames, piece: piece, margin: Self.margin)
        let sound = frames * 8 * 2
        length = sound + steps * 4 * (1 + Self.bands) * 4
        var name = Array((NSTemporaryDirectory() + "parts.XXXXXX").utf8CString)
        let file = mkstemp(&name)
        guard file >= 0 else { throw PartsTrouble.unreadable }
        unlink(name); defer { close(file) }
        // The room is taken at once. A disk that gets full later would otherwise end the app in the middle of a song.
        var room = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: off_t(length), fst_bytesalloc: 0)
        guard fcntl(file, F_PREALLOCATE, &room) != -1 else { throw PartsTrouble.unreadable }
        guard ftruncate(file, off_t(length)) == 0, let map = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0), map != MAP_FAILED else { throw PartsTrouble.unreadable }
        self.map = map
        parts = map.assumingMemoryBound(to: Int16.self)
        looks = (map + sound).assumingMemoryBound(to: Float.self)
        done = .allocate(capacity: pieces.count)
        for i in 0..<pieces.count { (done + i).initialize(to: Atomic(false)) }
    }
    deinit { munmap(map, length); done.deinitialize(count: pieces.count); done.deallocate() }

    public var seconds: Double { Double(frames) / Self.rate }
    public var progress: Double { Double(doneCount.load(ordering: .relaxed)) / Double(pieces.count) }
    public var isReady: Bool { doneCount.load(ordering: .relaxed) == pieces.count }
    func has(slot: Int) -> Bool { done[slot].load(ordering: .acquiring) }
    public func has(seconds: Double) -> Bool { has(slot: pieces.slot(at: Int(seconds * Self.rate))) }
    /// The next piece worth splitting: from where the song is, on to the end, then the beginning.
    public func nextSlot(from seconds: Double) -> Int? { pieces.order(from: Int(seconds * Self.rate)).first { !has(slot: $0) } }

    /// Takes one piece apart and keeps it. One at a time.
    public func split(_ slot: Int, of song: SongSound, with splitter: any PartsSplitting) {
        let whole = pieces.sound(slot, of: song, piece: splitter.piece)
        store(slot, splitter.split(whole), whole: whole)
    }

    private func store(_ slot: Int, _ found: [StereoSound], whole: StereoSound) {
        let first = slot * pieces.step, half = pieces.join / 2, start = first - pieces.margin
        let from = max(0, first - half), to = min(frames, first + pieces.step + half)
        let joinsBefore = slot > 0 && has(slot: slot - 1), joinsAfter = slot + 1 < pieces.count && has(slot: slot + 1)
        // What the model gave to no part belongs to the rest. So the four always add up to the song, and without them there is silence.
        var split = found
        var (left, right) = whole
        for part in SongPart.allCases where part != .rest {
            let one = found[part.rawValue]
            for i in left.indices { left[i] -= one.left[i]; right[i] -= one.right[i] }
        }
        split[SongPart.rest.rawValue] = (left, right)
        for p in split.indices {
            split[p].left.withUnsafeBufferPointer { l in split[p].right.withUnsafeBufferPointer { r in
                for i in from..<to {
                    var w: Float = 1
                    if joinsBefore, i < first + half { w = Float(i - first + half) / Float(pieces.join) }
                    if joinsAfter, i >= first + pieces.step - half { w = Float(first + pieces.step + half - i) / Float(pieces.join) }
                    let at = parts + i * 8 + p * 2
                    func mixed(_ new: Float, _ old: Int16) -> Int16 { Int16(max(-32767, min(32767, (w * new * Self.full + (1 - w) * Float(old)).rounded()))) }
                    at[0] = mixed(l[i - start], at[0]); at[1] = mixed(r[i - start], at[1])
                }
            } }
        }
        Looks.measure(self, from: from, to: to)
        if !done[slot].exchange(true, ordering: .acquiringAndReleasing) { doneCount.add(1, ordering: .relaxed) }
    }

    /// Loudness (0 to about 1) and bands of one part at one moment.
    public func look(_ part: SongPart, step: Int) -> UnsafeBufferPointer<Float> {
        .init(start: looks + (min(max(step, 0), steps - 1) * 4 + part.rawValue) * (1 + Self.bands), count: 1 + Self.bands)
    }

    /// Whether the singer is heard at a second, by the voice's own loudness.
    public func whenSung() -> (Double) -> Bool {
        let loud = (0..<steps).map { look(.voice, step: $0)[0] }, top = loud.sorted()[Int(Double(steps) * 0.95)]
        return { s in let i = Int(s * Double(44100 / Self.hop)); return loud.indices.contains(i) && loud[i] > max(0.004, top * 0.18) }
    }
    /// One part as a single channel, for listening to it.
    public func mono(_ part: SongPart) -> [Float] {
        (0..<frames).map { (Float(parts[$0 * 8 + part.rawValue * 2]) + Float(parts[$0 * 8 + part.rawValue * 2 + 1])) / (2 * Self.full) }
    }
}
