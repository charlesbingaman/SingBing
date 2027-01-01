import Foundation
import Shared
import Testing
@testable import Playback

/// A song with a name that says where it belongs: "A3" is song 3 of album A.
func song(_ name: String, artist: String? = nil, seconds: Double = 100) -> Track {
    var track = Track(path: name + ".m4a", title: name)
    track.album = String(name.prefix(1))
    track.artist = artist ?? "Artist " + track.album
    track.albumArtist = "Artist " + track.album
    track.seconds = seconds
    return track
}
func album(_ letter: String, _ count: Int) -> [Track] { (1...count).map { song(letter + "\($0)") } }

@Suite struct PlayQueueTests {
    let a = album("A", 5), b = album("B", 3)
    let source = QueueSource(kind: .album, name: "A")

    /// Titles, so that a failed test can be read.
    func names(_ items: [QueueItem], _ extra: [Track] = []) -> [String] {
        let all = Dictionary((a + b + extra).map { ($0.id, $0.title) }, uniquingKeysWith: { $1 })
        return items.map { all[$0.track] ?? "?" }
    }
    func now(_ queue: PlayQueue, _ extra: [Track] = []) -> String { names([queue.current].compactMap { $0 }, extra).first ?? "-" }

    @Test func songInAlbumQueuesTheRest() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 2)
        #expect(now(queue) == "A3")
        #expect(names(queue.rest) == ["A4", "A5"])
        #expect(queue.source == source)
    }

    @Test func addedSongsPlayFirstAndSurviveANewAlbum() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playLast([b[0]])
        queue.playNext([b[1]])
        #expect(names(queue.upNext) == ["B2", "B1"])
        queue.play(a, from: source, startingAt: 3)
        #expect(names(queue.upNext) == ["B2", "B1"])
        #expect(names(queue.rest) == ["A5"])
        _ = queue.finish()
        #expect(now(queue) == "B2")
        _ = queue.finish()
        _ = queue.finish()
        #expect(now(queue) == "A5")
        #expect(queue.finish() == .end)
        #expect(names(queue.history) == ["A1", "A4", "B2", "B1", "A5"])
    }

    @Test func replaceEmptiesBothLanesAndPlayNowNeither() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playLast([b[0]])
        queue.playNow([b[1], b[2]])
        #expect(now(queue) == "B2")
        #expect(names(queue.upNext) == ["B3", "B1"])
        #expect(names(queue.rest) == ["A2", "A3", "A4", "A5"])
        queue.replace(with: b, from: source, startingAt: 1)
        #expect(queue.upNext.isEmpty)
        #expect(names(queue.rest) == ["B3"])
    }

    @Test func afterThisAlbumGoesBehindItsLastSong() {
        let c = album("C", 2)
        var queue = PlayQueue(seed: 1)
        queue.play(a + c, from: source, startingAt: 3)
        queue.playAfterAlbum(b)
        #expect(names(queue.rest, c) == ["A5", "B1", "B2", "B3", "C1", "C2"])
        // While an added song interrupts album A.
        queue.playNow([b[0]])
        queue.playAfterAlbum([c[0]])
        #expect(names(queue.rest, c).prefix(3) == ["A5", "C1", "B1"])
    }

    @Test(arguments: ShuffleMode.allCases.filter { $0 != .off }) func shuffleCanBeTurnedBack(_ mode: ShuffleMode) {
        let c = album("C", 20)
        var queue = PlayQueue(seed: 7)
        queue.play(a + c + album("D", 4) + album("E", 4), from: source, startingAt: 2)
        let before = queue.rest
        queue.setShuffle(mode)
        #expect(queue.rest != before)
        #expect(now(queue) == "A3")
        queue.setShuffle(.off)
        #expect(queue.rest == before)
    }

    @Test func shuffleTurnedBackLeavesOutWhatPlayed() {
        var queue = PlayQueue(seed: 3)
        queue.play(a, from: source, startingAt: 0)
        queue.setShuffle(.songs)
        _ = queue.finish()
        _ = queue.finish()
        let played = Set(names(queue.history) + [now(queue)])
        queue.setShuffle(.off)
        #expect(names(queue.rest) == ["A1", "A2", "A3", "A4", "A5"].filter { !played.contains($0) })
    }

    @Test func shufflePlaysEverySongOnce() {
        for mode in ShuffleMode.allCases where mode != .albums {
            var queue = PlayQueue(seed: 11)
            queue.setShuffle(mode)
            queue.play(a + b, from: source, startingAt: mode == .off ? 0 : 4)
            while queue.finish() != .end {}
            #expect(names(queue.history).sorted() == names((a + b).map { QueueItem($0) }).sorted())
        }
    }

    @Test func shuffledAlbumsStayInOrder() {
        let c = album("C", 4)
        var queue = PlayQueue(seed: 5)
        queue.setShuffle(.albums)
        queue.play(a + b + c, from: source, startingAt: 6)
        #expect(names(queue.rest, c).first == "B3")
        let order = names(queue.rest, c).dropFirst()
        #expect(order.filter { $0.hasPrefix("A") } == ["A1", "A2", "A3", "A4", "A5"])
        #expect(order.filter { $0.hasPrefix("C") } == ["C1", "C2", "C3", "C4"])
    }

    @Test func spacedKeepsAnArtistApart() {
        // One artist has half of the songs, the hardest case that still works.
        let songs = (0..<20).map { song("X\($0)", artist: "Big") } + (0..<20).map { song("Y\($0)", artist: "Small \($0 % 4)") }
        for seed in 0..<50 as Range<UInt64> {
            var queue = PlayQueue(seed: seed)
            queue.setShuffle(.spaced)
            queue.play(songs, from: source)
            let artists = ([queue.current!] + queue.rest).map(\.artist)
            #expect(artists.count == 40)
            #expect(!zip(artists, artists.dropFirst()).contains { $0 == $1 }, "seed \(seed)")
        }
    }

    @Test func repeatAllStartsAgainAndRepeatOneStays() {
        var queue = PlayQueue(seed: 1)
        queue.play(b, from: source, startingAt: 2)
        queue.repeatMode = .one
        let same = queue.current!
        #expect(queue.finish() == .play(same))
        queue.repeatMode = .all
        #expect(queue.secondsLeft(at: 0) == nil)
        _ = queue.finish()
        #expect(now(queue) == "B1")
        #expect(names(queue.rest) == ["B2", "B3"])
        // Going on by hand leaves a repeated song.
        queue.repeatMode = .one
        queue.next()
        #expect(now(queue) == "B2")
    }

    @Test func songsAddedToAnEmptyQueueRepeatToo() {
        var queue = PlayQueue(seed: 1)
        queue.playLast(b)
        #expect(queue.current == nil)
        queue.repeatMode = .all
        var heard: [String] = []
        for _ in 0..<7 {
            _ = queue.finish()
            heard.append(now(queue))
        }
        #expect(heard == ["B1", "B2", "B3", "B1", "B2", "B3", "B1"])
    }

    @Test func whatFollowsIsKnownBeforehandEvenShuffled() {
        var queue = PlayQueue(seed: 9)
        queue.setShuffle(.songs)
        queue.repeatMode = .all
        queue.play(a, from: source)
        for _ in 0..<30 {
            let expected = queue.following
            _ = queue.finish()
            #expect(queue.current == expected)
        }
    }

    @Test func stopsAfterThisSongAndWaits() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.stopAfterSong()
        #expect(queue.following == nil)
        #expect(queue.secondsLeft(at: 40) == 60)
        guard case .wait(let item) = queue.finish() else { Issue.record("went on"); return }
        #expect(names([item]) == ["A2"])
        #expect(queue.stopPoint == .never)
    }

    @Test func stopsAfterTheAlbumAlsoWithAnInterruption() {
        var queue = PlayQueue(seed: 1)
        queue.play(a + b, from: source, startingAt: 3)
        queue.stopAfterAlbum()
        queue.playNext([b[0]])
        #expect(queue.secondsLeft(at: 0) == 300)
        guard case .play = queue.finish(), case .play = queue.finish() else { Issue.record("stopped early"); return }
        #expect(now(queue) == "A5")
        guard case .wait = queue.finish() else { Issue.record("went on"); return }
        #expect(now(queue) == "B1")
    }

    @Test func skippingPastTheStopForgetsIt() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.stopAfterSong()
        queue.next()
        #expect(queue.stopPoint == .never)
    }

    @Test func previousGivesBackTheOrder() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playNext([b[0]])
        queue.next()
        queue.next()
        #expect(now(queue) == "A2")
        queue.previous()
        #expect(now(queue) == "B1")
        queue.previous()
        #expect(now(queue) == "A1")
        #expect(names(queue.upNext) == ["B1"])
        #expect(names(queue.rest) == ["A2", "A3", "A4", "A5"])
        queue.previous()
        #expect(now(queue) == "A1")
    }

    @Test func jumpingAndGoingBack() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playLast(b)
        queue.jump(to: queue.upNext[1].id)
        #expect(now(queue) == "B2")
        #expect(names(queue.upNext) == ["B1", "B3"])
        queue.jump(to: queue.rest[2].id)
        #expect(now(queue) == "A4")
        #expect(names(queue.rest) == ["A5"])
        #expect(names(queue.upNext) == ["B1", "B3"])
        queue.goBack(to: queue.history[0].id)
        #expect(now(queue) == "A1")
        #expect(names(queue.rest) == ["A4", "A5"])
        #expect(names(queue.upNext) == ["B2", "B1", "B3"])
    }

    @Test func movingWithinAndBetweenLanes() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playLast(b)
        let (one, two, three) = (queue.upNext[0].id, queue.upNext[1].id, queue.upNext[2].id)
        queue.move([three], to: .upNext, before: one)
        #expect(names(queue.upNext) == ["B3", "B1", "B2"])
        queue.move([three, one], to: .upNext, before: one)
        #expect(names(queue.upNext) == ["B3", "B1", "B2"])
        queue.move([two], to: .rest, before: queue.rest[1].id)
        #expect(names(queue.rest) == ["A2", "B2", "A3", "A4", "A5"])
        queue.move([queue.rest[0].id], to: .upNext)
        #expect(names(queue.upNext) == ["B3", "B1", "A2"])
        #expect(queue.upNext.filter(\.isAdded).count == 3)
    }

    @Test func removedSongsStayAwayWhenRepeating() {
        var queue = PlayQueue(seed: 1)
        queue.play(b, from: source, startingAt: 0)
        queue.repeatMode = .all
        queue.remove([queue.rest[0].id])
        _ = queue.finish()
        _ = queue.finish()
        #expect(now(queue) == "B1")
        #expect(names(queue.rest) == ["B3"])
    }

    @Test func undoOfAWrongTapBringsEverythingBack() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 1)
        queue.playLast(b)
        let (upNext, rest, current) = (queue.upNext, queue.rest, queue.current!)
        queue.replace(with: b, from: QueueSource(kind: .album, name: "B"), position: 42)
        #expect(queue.undoable == .replace)
        #expect(queue.undo(at: 3) == PlayQueue.Return(item: current, position: 42))
        #expect(queue.upNext == upNext)
        #expect(queue.rest == rest)
        #expect(queue.source == source)
        #expect(names(queue.history) == ["B1"])
        #expect(queue.redo()?.item.map { names([$0]) } == ["B1"])
        #expect(queue.redoable == nil)
    }

    @Test func undoNeverBringsBackWhatPlayedSince() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.playLast([b[0], b[1]])
        queue.remove([queue.rest[1].id])
        _ = queue.finish()
        let playing = queue.current
        #expect(queue.undo() == nil)
        #expect(queue.current == playing)
        #expect(names(queue.upNext) == ["B2"])
        #expect(names(queue.rest) == ["A2", "A3", "A4", "A5"])
    }

    @Test func undoAfterGoingBackLosesNothing() {
        var queue = PlayQueue(seed: 1)
        queue.play(a, from: source, startingAt: 0)
        queue.next()
        queue.playLast([b[0]])
        queue.previous()
        #expect(queue.undo() == nil)
        #expect(now(queue) == "A1")
        #expect(names(queue.rest) == ["A2", "A3", "A4", "A5"])
        #expect(queue.upNext.isEmpty)
    }

    /// Thousands of random steps. Whatever the person does, no number appears twice and no added song gets lost.
    @Test(arguments: 0..<40 as Range<UInt64>) func holdsTogetherUnderAnything(_ seed: UInt64) throws {
        var dice = Dice(state: seed)
        var queue = PlayQueue(seed: seed)
        let library = (0..<12).flatMap { album(String(UnicodeScalar(UInt8(65 + $0))), 6) }
        for step in 0..<400 {
            let all = queue.upNext + queue.rest
            let some = Set(all.filter { _ in Int.random(in: 0..<6, using: &dice) == 0 }.map(\.id))
            let added = Set(queue.upNext.map(\.id))
            switch Int.random(in: 0..<18, using: &dice) {
            case 0: queue.play(library.shuffled(using: &dice), from: source, startingAt: Int.random(in: 0..<library.count, using: &dice))
            case 1: queue.play(Array(library.prefix(9)), from: source)
            case 2: queue.playNext([library[3], library[4]])
            case 3: queue.playLast([library[8]])
            case 4: queue.playAfterAlbum([library[20]])
            case 5: queue.playNow([library[1]])
            case 6: queue.remove(some)
            case 7: queue.move(some, to: Bool.random(using: &dice) ? .upNext : .rest, before: all.randomElement(using: &dice)?.id)
            case 8:
                queue.setShuffle(ShuffleMode.allCases.randomElement(using: &dice)!)
                #expect(Set(queue.upNext.map(\.id)) == added)
            case 9: queue.repeatMode = RepeatMode.allCases.randomElement(using: &dice)!
            case 10: _ = queue.undo()
            case 11: _ = queue.redo()
            case 12: queue.previous()
            case 13: if let item = all.randomElement(using: &dice) { queue.jump(to: item.id) }
            case 14: if let item = queue.history.randomElement(using: &dice) { queue.goBack(to: item.id) }
            case 15: queue.stopAfterAlbum()
            default:
                let expected = queue.following
                let result = queue.finish()
                if let expected { #expect(result == .play(expected)) }
            }
            let ids = (queue.history + [queue.current].compactMap { $0 } + queue.upNext + queue.rest).map(\.id)
            #expect(Set(ids).count == ids.count, "step \(step)")
            #expect(queue.upNext.filter(\.isAdded).count == queue.upNext.count, "step \(step)")
            #expect(queue.rest.filter(\.isAdded).isEmpty, "step \(step)")
        }
        let copy = try PropertyListDecoder().decode(PlayQueue.self, from: PropertyListEncoder().encode(queue))
        #expect(copy.state == queue.state)
    }
}
