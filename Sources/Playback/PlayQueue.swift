import Foundation
import Shared

/// One place in the queue. The same song can be there twice, so a place has a number of its own.
/// It holds only what the queue's rules need; the library knows the rest.
public struct QueueItem: Identifiable, Hashable, Codable, Sendable {
    public internal(set) var id = 0
    public let track: TrackID
    public let album: AlbumID
    /// Folded, for shuffling an artist's songs apart.
    public let artist: String
    public let seconds: Double
    /// Here because the person put it there, not because it belongs to what is playing.
    public internal(set) var isAdded = false
    /// Its place in the source, which stays the same when the source starts again.
    var slot: Int?
    /// Which run through the source it belongs to.
    var pass = 0

    public init(_ track: Track) {
        self.track = track.id
        album = track.albumID
        artist = track.artist.folded
        seconds = track.seconds
    }
}

/// What "Playing From" names.
public struct QueueSource: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case album, artist, genre, composer, playlist, search, songs }
    public var kind: Kind
    public var name: String
    /// Whatever the library needs to open it again.
    public var key: String
    public init(kind: Kind, name: String, key: String = "") { (self.kind, self.name, self.key) = (kind, name, key) }
}

public enum ShuffleMode: String, Codable, Sendable, CaseIterable {
    case off, songs
    /// Albums in a random order, each one played through in its own.
    case albums
    /// Songs in a random order, with one artist's songs kept apart.
    case spaced
}

public enum RepeatMode: String, Codable, Sendable, CaseIterable { case off, all, one }

public enum StopPoint: Hashable, Codable, Sendable {
    case never
    /// The place in the queue after which it stops.
    case song(Int)
    case album(AlbumID)
}

/// The rules of the queue, without any sound.
///
/// Two lanes: `upNext` holds what the person added and always plays first, `rest` holds what is left of the
/// source. Adding to one never empties the other. Every change can be undone, and an undo never brings back
/// songs that have played in the meantime.
public struct PlayQueue: Codable, Sendable {
    public enum Lane: String, Codable, Sendable { case upNext, rest }

    /// Names the change in the Edit menu.
    public enum Change: String, Codable, Sendable {
        case play, playNow, playNext, playLast, playAfterAlbum, jump, goBack, move, remove, clear, shuffle
    }

    /// What should be heard after a song ended or the person moved on.
    public enum Step: Equatable, Sendable {
        case play(QueueItem)
        /// It is the new current song, but waits for the person.
        case wait(QueueItem)
        /// Nothing is left.
        case end
    }

    struct State: Codable, Equatable, Sendable {
        var history: [QueueItem] = []
        var current: QueueItem?
        var upNext: [QueueItem] = []
        var rest: [QueueItem] = []
        var source: QueueSource?
        /// The whole source in its own order, for starting again.
        var whole: [QueueItem] = []
        /// The order `rest` had before it was shuffled, for turning that off.
        var plainOrder: [Int] = []
        var shuffle = ShuffleMode.off
        /// The same numbers give the same order, so what plays next is known before it happens.
        var dice: Dice
        var nextID = 1
        var pass = 0
    }

    struct Undoable: Codable, Sendable {
        var change: Change
        var state: State
        /// Whether it put another song in place of the one that was playing.
        var changedSong: Bool
        /// How many songs it was about.
        var count: Int
    }

    private(set) var state: State
    private var past: [Undoable] = []
    private var future: [Undoable] = []
    public var repeatMode = RepeatMode.off
    public private(set) var stopPoint = StopPoint.never
    /// Counts the changes that undo can take back, so that whoever keeps undo steps notes only real ones.
    public private(set) var edits = 0

    static let historyLimit = 500
    static let undoLimit = 100

    public init(seed: UInt64 = .random(in: .min ... .max)) { state = State(dice: Dice(state: seed)) }

    /// Undo steps belong to one run of the app and are not saved.
    private enum CodingKeys: CodingKey { case state, repeatMode, stopPoint }

    // MARK: What is there

    /// Oldest first.
    public var history: [QueueItem] { state.history }
    public var current: QueueItem? { state.current }
    public var upNext: [QueueItem] { state.upNext }
    public var rest: [QueueItem] { state.rest }
    public var source: QueueSource? { state.source }
    public var shuffle: ShuffleMode { state.shuffle }
    public var undoable: Change? { past.last?.change }
    public var redoable: Change? { future.last?.change }
    /// How many songs `undoable` was about.
    public var undoableCount: Int { past.last?.count ?? 0 }
    public var isEmpty: Bool { state.current == nil && state.upNext.isEmpty && state.rest.isEmpty }

    /// Seconds until it falls silent, or nil if it repeats for good.
    public func secondsLeft(at position: Double) -> Double? {
        var left = max(0, (state.current?.seconds ?? 0) - position)
        if state.current != nil, stopsAfterCurrent { return left }
        if repeatMode == .one, state.current != nil { return nil }
        let ahead = state.upNext + state.rest
        switch stopPoint {
        case .song(let id):
            guard let end = ahead.firstIndex(where: { $0.id == id }) else { break }
            return left + ahead[...end].reduce(0) { $0 + $1.seconds }
        case .album(let album):
            if let end = ahead.lastIndex(where: { $0.album == album }) { return left + ahead[...end].reduce(0) { $0 + $1.seconds } }
        case .never: break
        }
        if repeatMode == .all { return nil }
        left += ahead.reduce(0) { $0 + $1.seconds }
        return left
    }

    /// The place after which it stops, for a mark in the list. Nil if it plays on.
    public var stopItem: Int? {
        switch stopPoint {
        case .never: nil
        case .song(let id): id
        case .album(let album): (state.upNext + state.rest).last { $0.album == album }?.id ?? state.current?.id
        }
    }

    // MARK: Playing something

    /// A tap on a song in a list: it plays, and the list follows. Whatever was to come before is gone, also what
    /// the person added; undo brings it back. Without a start, a shuffled list starts anywhere and a plain one at its top.
    /// - Parameter shuffle: a new mode in the same step, or nil to keep the one there is.
    @discardableResult
    public mutating func play(_ tracks: [Track], from source: QueueSource, startingAt start: Int? = nil, shuffle: ShuffleMode? = nil, position: Double = 0) -> Step {
        guard !tracks.isEmpty, start.map(tracks.indices.contains) ?? true else { return currentStep }
        edit(.play, count: tracks.count) { state in
            state.retire()
            if let shuffle { state.shuffle = shuffle }
            state.upNext = []
            state.source = source
            state.whole = tracks.enumerated().map { slot, track in
                var item = QueueItem(track)
                item.slot = slot
                return item
            }
            state.begin(at: start)
        }
        return currentStep
    }

    /// The rest of an album that was still being looked up when one of its songs began. The song plays on, and this is
    /// part of the step that started it, so there is nothing more to undo.
    /// - Returns: whether that song was still the only one of its source.
    @discardableResult
    public mutating func complete(with tracks: [Track], at place: Int) -> Bool {
        guard tracks.indices.contains(place), let old = state.current, old.track == tracks[place].id, old.slot == 0, state.whole.count == 1, state.whole[0].track == old.track else { return false }
        state.whole = tracks.enumerated().map { slot, track in
            var item = QueueItem(track)
            item.slot = slot
            return item
        }
        let items = state.whole.map { item in var item = state.number(item); item.pass = old.pass; return item }
        state.current?.slot = place
        // What the person added meanwhile stays behind the album.
        let added = state.rest
        state.rest = Array(items[(place + 1)...])
        if state.shuffle != .off { state.shuffleRest(items[..<place]) }
        state.rest += added
        return true
    }

    /// At once, before everything else. Both lanes stay as they are.
    @discardableResult
    public mutating func playNow(_ tracks: [Track], position: Double = 0) -> Step {
        guard !tracks.isEmpty else { return currentStep }
        edit(.playNow, at: position, count: tracks.count) { state in
            state.retire()
            var items = state.number(tracks, added: true)
            state.current = items.removeFirst()
            state.upNext.insert(contentsOf: items, at: 0)
        }
        return currentStep
    }

    // MARK: Adding

    public mutating func playNext(_ tracks: [Track], position: Double = 0) {
        add(tracks, .playNext, position) { state, items in state.upNext.insert(contentsOf: items, at: 0) }
    }

    /// At the very end, behind what is left of the source.
    public mutating func playLast(_ tracks: [Track], position: Double = 0) {
        add(tracks, .playLast, position) { state, items in state.rest += items }
    }

    /// Where they were dropped: before the item with this number, or at the end of the lane.
    public mutating func insert(_ tracks: [Track], in lane: Lane, before target: Int?, position: Double = 0) {
        add(tracks, lane == .upNext ? .playNext : .playLast, position) { state, items in
            state[lane].insert(contentsOf: items, at: target.flatMap { id in state[lane].firstIndex { $0.id == id } } ?? state[lane].endIndex)
        }
    }

    /// Behind what is left of the album that is playing, before what follows it.
    public mutating func playAfterAlbum(_ tracks: [Track], position: Double = 0) {
        add(tracks, .playAfterAlbum, position) { state, items in
            // A song the person added may interrupt the source. Its album is then the one that goes on.
            let album = state.current.flatMap { $0.isAdded ? nil : $0.album } ?? state.rest.first?.album
            let end = state.rest.firstIndex { $0.album != album } ?? state.rest.endIndex
            state.rest.insert(contentsOf: items.map { item in
                var item = item
                item.isAdded = false
                return item
            }, at: end)
        }
    }

    private mutating func add(_ tracks: [Track], _ change: Change, _ position: Double, _ place: (inout State, [QueueItem]) -> Void) {
        guard !tracks.isEmpty else { return }
        edit(change, at: position, count: tracks.count) { state in place(&state, state.number(tracks, added: true)) }
    }

    // MARK: Arranging

    /// Before the item with this number, or at the end of the lane.
    public mutating func move(_ ids: Set<Int>, to lane: Lane, before target: Int? = nil, position: Double = 0) {
        edit(.move, at: position, count: ids.count) { state in
            let moving = (state.upNext + state.rest).filter { ids.contains($0.id) }.map { item in
                var item = item
                item.isAdded = lane == .upNext || item.slot == nil
                return item
            }
            guard !moving.isEmpty else { return }
            let old = state[lane]
            // A target that moves too stands for the next one that stays.
            let stays = target.flatMap { target in old.firstIndex { $0.id == target } }
                .flatMap { old[$0...].first { !ids.contains($0.id) }?.id }
            state.upNext.removeAll { ids.contains($0.id) }
            state.rest.removeAll { ids.contains($0.id) }
            let place = stays.flatMap { id in state[lane].firstIndex { $0.id == id } } ?? state[lane].endIndex
            state[lane].insert(contentsOf: moving, at: place)
        }
    }

    /// Removed songs don't come back when the source repeats.
    public mutating func remove(_ ids: Set<Int>, position: Double = 0) {
        edit(.remove, at: position, count: ids.count) { $0.remove { ids.contains($0.id) } }
    }

    public mutating func clear(_ lane: Lane, position: Double = 0) {
        let ids = Set(state[lane].map(\.id))
        edit(.clear, at: position, count: ids.count) { $0.remove { ids.contains($0.id) } }
    }

    /// The library no longer has these songs. Not a change the person made, so there is nothing to undo.
    public mutating func forget(_ tracks: Set<TrackID>) {
        let drop: (QueueItem) -> Bool = { tracks.contains($0.track) }
        func clean(_ state: inout State) {
            state.history.removeAll(where: drop)
            state.upNext.removeAll(where: drop)
            state.rest.removeAll(where: drop)
            state.whole.removeAll(where: drop)
        }
        clean(&state)
        for index in past.indices { clean(&past[index].state) }
        for index in future.indices { clean(&future[index].state) }
    }

    // MARK: Modes

    /// Turning it off gives the order back as if it had never been on, without the songs played since.
    public mutating func setShuffle(_ mode: ShuffleMode, position: Double = 0) {
        guard mode != state.shuffle else { return }
        edit(.shuffle, at: position) { state in
            if state.shuffle != .off { state.unshuffle() }
            state.shuffle = mode
            if mode != .off { state.shuffleRest() }
        }
    }

    public mutating func stopAfterSong(_ on: Bool = true) { stopPoint = on ? state.current.map { .song($0.id) } ?? .never : .never }
    public mutating func stopAfterAlbum(_ on: Bool = true) { stopPoint = on ? state.current.map { .album($0.album) } ?? .never : .never }
    /// After any song that is still to come.
    public mutating func stop(after id: Int) { stopPoint = .song(id) }

    // MARK: Moving through it

    /// What follows by itself when the current song ends, or nil if it stops there. For opening the next file early.
    public var following: QueueItem? {
        var copy = self
        copy.past = []
        copy.future = []
        if case .play(let item) = copy.finish() { return item }
        return nil
    }

    /// The current song played to its end.
    public mutating func finish() -> Step {
        guard let current = state.current else { return next() }
        if stopsAfterCurrent {
            stopPoint = .never
            state.advance(repeating: repeatMode == .all)
            return state.current.map { .wait($0) } ?? .end
        }
        if repeatMode == .one { return .play(current) }
        return next()
    }

    /// The person wants the next song, or there is none yet. Repeating one song doesn't hold them back.
    @discardableResult
    public mutating func next() -> Step {
        state.advance(repeating: repeatMode == .all)
        dropPassedStopPoint()
        return currentStep
    }

    /// Everything has played. Once more from the top.
    public mutating func restart() -> Step {
        guard state.current == nil, state.upNext.isEmpty, state.rest.isEmpty else { return currentStep }
        state.begin(at: nil)
        return currentStep
    }

    /// The song before this one. It comes back with everything after it, in order.
    @discardableResult
    public mutating func previous() -> Step {
        state.stepBack()
        dropPassedStopPoint()
        return currentStep
    }

    /// To a song that is still to come. In the source, the songs before it are skipped. In Up Next they stay.
    @discardableResult
    public mutating func jump(to id: Int, position: Double = 0) -> Step {
        if let place = state.upNext.firstIndex(where: { $0.id == id }) {
            edit(.jump, at: position) { state in
                state.retire()
                state.current = state.upNext.remove(at: place)
            }
        } else if let place = state.rest.firstIndex(where: { $0.id == id }) {
            edit(.jump, at: position) { state in
                state.retire()
                state.current = state.rest[place]
                state.rest.removeFirst(place + 1)
            }
        }
        return currentStep
    }

    /// To a song in the history. What came after it follows again.
    @discardableResult
    public mutating func goBack(to id: Int, position: Double = 0) -> Step {
        guard state.history.contains(where: { $0.id == id }) else { return currentStep }
        edit(.goBack, at: position) { state in
            while state.current?.id != id { state.stepBack() }
        }
        return currentStep
    }

    private var currentStep: Step { state.current.map { .play($0) } ?? .end }

    private var stopsAfterCurrent: Bool {
        switch stopPoint {
        case .never: false
        case .song(let id): state.current?.id == id
        // Songs the person added may interrupt an album, so it is over only when neither lane goes on with it.
        case .album(let album): !albumGoesOn(album)
        }
    }

    private func albumGoesOn(_ album: AlbumID) -> Bool {
        state.rest.first?.album == album || state.upNext.contains { $0.album == album }
    }

    /// The person skipped over the place where it should have stopped.
    private mutating func dropPassedStopPoint() {
        switch stopPoint {
        case .never: break
        case .song(let id):
            if state.current?.id != id, !(state.upNext + state.rest).contains(where: { $0.id == id }) { stopPoint = .never }
        case .album(let album):
            if state.current?.album != album, !albumGoesOn(album) { stopPoint = .never }
        }
    }

    // MARK: Undo

    private mutating func edit(_ change: Change, at position: Double = 0, count: Int = 1, _ body: (inout State) -> Void) {
        let before = state
        body(&state)
        guard state != before else { return }
        edits += 1
        past.append(Undoable(change: change, state: before, changedSong: before.current?.id != state.current?.id, count: count))
        if past.count > Self.undoLimit { past.removeFirst() }
        future = []
        dropPassedStopPoint()
    }

    /// Brings back what was to come before the last change. The song that is playing plays on, whatever the change was.
    public mutating func undo() { Self.step(&state, &past, &future) }
    public mutating func redo() { Self.step(&state, &future, &past) }

    private static func step(_ now: inout State, _ from: inout [Undoable], _ to: inout [Undoable]) {
        guard let old = from.popLast() else { return }
        to.append(Undoable(change: old.change, state: now, changedSong: old.changedSong, count: old.count))
        var back = old.state
        back.nextID = max(back.nextID, now.nextID)
        // Songs that played stay played.
        let played = Set((now.history + [now.current].compactMap { $0 }).map(\.id))
        // Ones the person went back over stay ahead, unless going back is what is being undone.
        let wasBehind = old.changedSong ? [] : Set((old.state.history + [old.state.current].compactMap { $0 }).map(\.id))
        back.upNext = now.upNext.filter { wasBehind.contains($0.id) } + back.upNext.filter { !played.contains($0.id) }
        back.rest = now.rest.filter { wasBehind.contains($0.id) } + back.rest.filter { !played.contains($0.id) }
        // A song from another source has no place in this one. It counts as one that came in between.
        let known = Dictionary((back.history + [back.current].compactMap { $0 } + old.state.upNext + old.state.rest).map { ($0.id, $0) }) { first, _ in first }
        func fit(_ item: QueueItem) -> QueueItem {
            if let same = known[item.id] { return same }
            guard old.changedSong, item.slot != nil else { return item }
            var item = item
            item.slot = nil
            item.isAdded = true
            return item
        }
        back.history = now.history.map(fit)
        back.current = now.current.map(fit)
        now = back
    }
}

// MARK: - The moves themselves

extension PlayQueue.State {
    subscript(lane: PlayQueue.Lane) -> [QueueItem] {
        get { lane == .upNext ? upNext : rest }
        set { if lane == .upNext { upNext = newValue } else { rest = newValue } }
    }

    mutating func number(_ item: QueueItem) -> QueueItem {
        var item = item
        item.id = nextID
        item.pass = pass
        nextID += 1
        return item
    }

    mutating func number(_ tracks: [Track], added: Bool) -> [QueueItem] {
        tracks.map { track in
            var item = number(QueueItem(track))
            item.isAdded = added
            return item
        }
    }

    /// The current song goes into the history.
    mutating func retire() {
        guard let old = current else { return }
        history.append(old)
        if history.count > PlayQueue.historyLimit { history.removeFirst(history.count - PlayQueue.historyLimit) }
        current = nil
    }

    /// A fresh pass through the whole source.
    mutating func begin(at start: Int?, avoiding last: TrackID? = nil) {
        pass += 1
        var items: [QueueItem] = []
        for item in whole { items.append(number(item)) }
        guard !items.isEmpty else { return }
        if shuffle == .off {
            let first = start ?? 0
            current = items[first]
            rest = Array(items[(first + 1)...])
            plainOrder = []
        } else if let start {
            current = items[start]
            rest = Array(items[(start + 1)...])
            shuffleRest(items[..<start])
        } else {
            plainOrder = items.map(\.id)
            rest = dice.order(items, shuffle)
            // Repeating shouldn't play the same song twice in a row.
            if rest.count > 1, rest[0].track == last { rest.append(rest.removeFirst()) }
            current = rest.removeFirst()
        }
    }

    mutating func advance(repeating: Bool) {
        let last = current
        // Songs added to an empty queue are all there is, so they are what repeats.
        if let last, source == nil, last.slot == nil {
            var again = last
            again.slot = (whole.last?.slot ?? -1) + 1
            again.isAdded = false
            whole.append(again)
        }
        retire()
        if !upNext.isEmpty { current = upNext.removeFirst() }
        else if !rest.isEmpty { current = rest.removeFirst() }
        else if repeating { begin(at: nil, avoiding: whole.count > 1 ? last?.track : nil) }
    }

    mutating func stepBack() {
        guard let before = history.popLast() else { return }
        if let old = current {
            if old.isAdded { upNext.insert(old, at: 0) } else { rest.insert(old, at: 0) }
        }
        current = before
    }

    mutating func remove(where gone: (QueueItem) -> Bool) {
        let slots = Set((upNext + rest).filter { gone($0) && $0.pass == pass }.compactMap(\.slot))
        upNext.removeAll(where: gone)
        rest.removeAll(where: gone)
        whole.removeAll { $0.slot.map(slots.contains) ?? false }
    }

    /// - Parameter earlier: songs of the source from before the one that started it. They join in now,
    ///   and leave again when shuffle is turned off.
    mutating func shuffleRest(_ earlier: ArraySlice<QueueItem>? = nil) {
        plainOrder = rest.map(\.id)
        if shuffle == .albums, let album = current?.album {
            // The album that is playing goes on first.
            let same = rest.prefix { $0.album == album }
            let others = rest.dropFirst(same.count) + (earlier ?? []).filter { $0.album != album }
            rest = same + dice.order(Array(others), .albums)
            return
        }
        var pool = rest
        if let earlier { pool += earlier } else if source != nil {
            let present = Set((rest + upNext + history + [current].compactMap { $0 }).filter { $0.pass == pass }.compactMap(\.slot))
            for item in whole where !(item.slot.map(present.contains) ?? true) { pool.append(number(item)) }
        }
        rest = dice.order(pool, shuffle, after: current?.artist)
    }

    mutating func unshuffle() {
        let places = Dictionary(uniqueKeysWithValues: plainOrder.enumerated().map { ($1, $0) })
        let known = rest.filter { places[$0.id] != nil }.sorted { places[$0.id]! < places[$1.id]! }
        // Added while it was shuffled: a place without a slot. What joined in only for shuffling goes.
        rest = known + rest.filter { places[$0.id] == nil && $0.slot == nil }
        plainOrder = []
    }
}

/// Random numbers that can be saved and repeated (SplitMix64).
struct Dice: RandomNumberGenerator, Codable, Equatable, Sendable {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func order(_ items: [QueueItem], _ mode: ShuffleMode, after artist: String? = nil) -> [QueueItem] {
        switch mode {
        case .off: return items
        case .songs: return items.shuffled(using: &self)
        case .albums:
            var order: [AlbumID] = []
            let albums = Dictionary(grouping: items, by: \.album)
            for item in items where !order.contains(item.album) { order.append(item.album) }
            return order.shuffled(using: &self).flatMap { albums[$0]! }
        case .spaced: return spaced(items, after: artist)
        }
    }

    /// Always takes from an artist with the most songs left once waiting any longer would force two in a row,
    /// and otherwise any song whose artist didn't just play.
    private mutating func spaced(_ items: [QueueItem], after artist: String?) -> [QueueItem] {
        var left = Dictionary(grouping: items.shuffled(using: &self), by: \.artist)
        // A dictionary's own order changes from run to run.
        var artists = left.keys.sorted()
        var last = artist
        var result: [QueueItem] = []
        result.reserveCapacity(items.count)
        while result.count < items.count {
            let remaining = items.count - result.count
            let most = artists.max { left[$0]!.count < left[$1]!.count }!
            let pick: String
            if most != last, left[most]!.count * 2 > remaining { pick = most } else {
                let others = remaining - (last.flatMap { left[$0]?.count } ?? 0)
                if others == 0 { pick = last! } else {
                    // By number of songs, so that every song is as likely as any other.
                    var number = Int.random(in: 0..<others, using: &self)
                    pick = artists.first { name in
                        guard name != last else { return false }
                        number -= left[name]!.count
                        return number < 0
                    }!
                }
            }
            result.append(left[pick]!.removeLast())
            if left[pick]!.isEmpty {
                left[pick] = nil
                artists.removeAll { $0 == pick }
            }
            last = pick
        }
        return result
    }
}
