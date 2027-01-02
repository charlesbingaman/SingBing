import Analysis
import AppKit
import Foundation
import MusicLibrary
@testable import Playback
import Shared
import SongParts
import SwiftUI
import Testing
@testable import SingBing

extension OneApp {
    /// The words of the song on Now Playing, in motion.
    @MainActor @Suite struct LyricsTests {
        private static func list(in view: NSView) -> NSScrollView? {
            if let one = view as? NSScrollView, one.documentView.map({ $0.frame.height > one.frame.height * 1.05 }) == true, one.frame.width > 400 { return one }
            for sub in view.subviews { if let hit = list(in: sub) { return hit } }
            return nil
        }
        /// The demo's second song has a line every four seconds, the first one after two.
        private static func open(_ layout: CardLayout) async throws -> (AppModel, DragTests.Hand, () -> Void) {
            let app = try await AppTests.app(), hand = DragTests.Hand(app, CGSize(width: 1500, height: 800)), before = (app.settings.choices.layout, app.wordsTab)
            app.windowSize = CGSize(width: 1500, height: 800)
            app.settings.choices.layout = layout
            (app.page, app.songView, app.wordsTab, app.isVisible) = (.nowPlaying, nil, "lyrics", true)
            let songs = try await app.library.tracks(TrackFilter(), sort: .album)
            let song = try #require(songs.first { Demo.words(for: $0).0 != nil && $0.seconds > 40 })
            app.play([song], from: QueueSource(kind: .album, name: song.album, key: song.albumID.value), at: 0)
            try await AppTests.until("the words") { app.now.lyrics?.isSynced == true }
            // A window that is on no screen counts as hidden, and then nothing moves.
            try await hand.settle(0.6); app.isVisible = true
            return (app, hand, { hand.close(); app.player.pause(); (app.settings.choices.layout, app.wordsTab) = before; app.page = .library })
        }

        /// macOS moves no scroll view while the Mac's screen is off, neither in a test nor in the app.
        nonisolated private static var screenIsOn: Bool { CGDisplayIsAsleep(CGMainDisplayID()) == 0 }

        /// A test that plays must never answer the media keys in place of the app that somebody listens to.
        @Test func testsLeaveTheMediaKeysAlone() async throws { #expect(try await AppTests.app().takesMediaKeys == false) }

        @Test func rows() throws {
            func line(_ start: Double, _ text: String) -> Lyrics.Line { .init(start: start, text: text) }
            let rows = try #require(WordRows(Lyrics(lines: [line(12, "One two"), line(16, "Three"), line(18, ""), line(30, "Four")], source: "Test"), hasIntro: true))
            #expect(rows.rows.map(\.text) == [nil, "One two", "Three", nil, "Four"], "The silence of twelve seconds is a row, the one of four isn't")
            #expect(rows.spot(at: 5) == .init(now: 0, lit: 0) && rows.spot(at: 9.2) == .init(now: 0, lit: 1) && rows.spot(at: 11.5) == .init(now: 0, lit: 3))
            #expect(rows.spot(at: 11.85).now == 0 && rows.spot(at: 11.9).now == 1, "It lights up 120 milliseconds early")
            #expect(rows.spot(at: 20).now == 3 && rows.spot(at: 31).now == 4 && !rows.spot(at: 31).isOver && rows.spot(at: 40).isOver)
            var row = rows.rows[1]
            #expect(row.lit(at: 12) == 0 && row.lit(at: 12.6) > 3 && row.lit(at: 15) == 7, "Without times of the words it fills evenly")
            row.words = [.init(first: 0, count: 3, start: 12, end: 12.02), .init(first: 4, count: 3, start: 14, end: 15)]
            #expect(abs(row.lit(at: 12.04) - 1.5) < 0.01 && row.lit(at: 13) == 3 && abs(row.lit(at: 14.5) - 5.5) < 0.01 && row.lit(at: 20) == 7)
        }

        /// The times of heard words go to the same rows. A line that wasn't understood lights up as a whole.
        @Test func rowsOfHeardWords() throws {
            func word(_ text: String, _ start: Double, _ sure: Double = 1) -> SungWords.Word { .init(text: text, start: start, end: start + 0.5, sure: sure) }
            var sung = SungWords(heard: [])
            sung.lines = [.init(words: [word("One", 12), word("two", 14)]), .init(words: [word("Three", 16, 0.5), word("four", 17, 0.5)]), .init(words: [word("Five", 30)])]
            let rows = try #require(WordRows(heard: sung, hasIntro: true)).rows
            #expect(rows.map(\.text) == [nil, "One two", "Three four", nil, "Five"] && rows.map(\.id) == [0, 1, 2, 3, 4])
            #expect(rows[1].lit(at: 13) == 3 && abs(rows[1].lit(at: 14.25) - 5.5) < 0.01 && rows[1].end == 16)
            #expect(rows[2].words.isEmpty && rows[2].lit(at: 16) == 0 && rows[2].lit(at: 16.3) == 10 && rows[3].start == 17.5 && rows[3].end == 30)
        }

        private struct Power: PowerSensing { let now: Allowance; func allowance() -> Allowance { now }; func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } } }
        private final class Count: @unchecked Sendable { var heard = 0 }
        /// While the words are on the screen, the song is listened to once. The sound doesn't know, and it isn't done twice.
        /// What was heard can arrive in the middle of a line.
        @Test func theLightNeverGoesBack() throws {
            func words(_ late: Double, _ sure: Double) -> SungWords {
                SungWords(heard: (0..<12).map { n in
                    let start = Double(n / 4) * 5 + Double(n % 4) * 0.5 + late
                    return SungWords.Word(text: "word", start: start, end: start + 0.5, sure: sure)
                })
            }
            let old = words(0, 0.5), new = words(1, 1)
            #expect(old.lines.count == 3)
            let now = SungText.keep(old, at: 6, in: new)
            #expect(now.lines[0] == new.lines[0] && now.lines[1] == old.lines[1] && now.lines[2] == new.lines[2])
            #expect(SungText.keep(old, at: -1, in: new) == new && SungText.keep(nil, at: 6, in: new) == new)
        }
        @Test func theSingerIsHeardOnceBehindTheWords() async throws {
            let app = try await AppTests.makeApp { FixedShares() }, count = Count()
            let songs = try await app.library.tracks(TrackFilter(), sort: .album), song = try #require(songs.first { Demo.words(for: $0).0?.isSynced == true })
            let lyrics = try #require(Demo.words(for: song).0), late = 0.7
            let said = try #require(SungWords(lyrics, length: song.seconds)).lines.flatMap(\.words).map { SungWords.Word(text: $0.text, start: $0.start + late, end: $0.end + late, sure: 0.9) }
            app.sung.hear = { _ in count.heard += 1; return said }
            // No line is being sung when the times come, or that one would stay as it was.
            app.sung.place = { -1 }
            app.stage.shop.patience = 0.1
            app.power = Power(now: .next(2))
            defer { app.player.pause() }
            app.play([song], from: QueueSource(kind: .album, name: song.album, key: song.albumID.value), at: 0)
            try await AppTests.until("the words") { app.sung.isWaiting && app.player.isPlaying }
            app.wordViews = 1
            try await Task.sleep(for: .milliseconds(400))
            #expect(app.stage.shop.state == .idle && count.heard == 0, "On battery nobody listens for that")
            app.wordViews = 0; app.power = Power(now: .all); try await Task.sleep(for: .milliseconds(100)); app.wordViews = 1
            try await AppTests.until("the heard words") { app.sung.heard != nil }
            let first = try #require(app.sung.heard?.lines.first), row = try #require(app.wordRows()?.rows.first)
            #expect(abs(first.start - lyrics.lines.first { !$0.text.isEmpty }!.start! - late) < 0.01 && row.start == first.start && row.words.count == first.words.count)
            #expect(count.heard == 1 && !app.stage.shop.core.hasSound, "The sound got parts that nobody asked for")
            try await AppTests.until("the end of the work") { app.stage.shop.state == .idle && app.stage.shop.song == nil }
            // Another app with the same files knows it from the start.
            let again = SungText(storage: app.storage)
            again.show(song.id, lyrics, length: song.seconds)
            #expect(again.heard == app.sung.heard && !again.isWaiting)
            // A phone gets the same, and only for these words.
            let sent = try #require(SungText.kept(song.id, lyrics, length: song.seconds, in: app.storage))
            #expect(try JSONDecoder().decode(SungWords.self, from: JSONEncoder().encode(sent)) == app.sung.heard)
            var other = lyrics; other.lines.append(.init(start: song.seconds - 1, text: "One more"))
            again.show(song.id, other, length: song.seconds)
            #expect(SungText.kept(song.id, other, length: song.seconds, in: app.storage) == nil)
            #expect(again.heard == nil && again.isWaiting, "Other words have to be listened for anew")
        }

        @Test(.enabled(if: screenIsOn, "The Mac's screen is off")) func theWordsGlide() async throws {
            let (app, hand, close) = try await Self.open(.reading)
            defer { close() }
            app.player.seek(to: 12.5); try await hand.settle(1.5)
            let list = try #require(Self.list(in: hand.view), "no list"), height = list.documentView?.frame.height
            var way: [Double] = [], heights: Set<Double> = []
            // Over the beginning of two lines, at 14 and 18 seconds.
            let end = Date(timeIntervalSinceNow: 6)
            while Date() < end {
                hand.view.layoutSubtreeIfNeeded()
                way.append(list.contentView.bounds.minY); heights.insert((list.documentView?.frame.height ?? 0).rounded())
                try await Task.sleep(for: .milliseconds(8))
            }
            let steps = zip(way, way.dropFirst()).map { $1 - $0 }, all = way.last! - way[0]
            print("WAY", all, "largest step", steps.max() ?? 0, "back", steps.min() ?? 0, "moving", steps.filter { abs($0) > 0.1 }.count, "heights", heights, height ?? 0)
            #expect(heights.count == 1, "The list changes its height while it moves: \(heights)")
            #expect(all > 40 && (steps.min() ?? 0) > -0.6, "It moves on by \(all), and back by \(steps.min() ?? 0)")
            #expect((steps.max() ?? 0) < all * 0.35, "It jumps by \(steps.max() ?? 0) of \(all)")
        }

        /// Whoever scrolls reads in peace: the words stay for four seconds and glide back.
        @Test(.enabled(if: screenIsOn, "The Mac's screen is off")) func aHandKeepsThem() async throws {
            let (app, hand, close) = try await Self.open(.reading)
            defer { close() }
            app.player.seek(to: 20.5); try await hand.settle(1)
            let list = try #require(Self.list(in: hand.view), "no list"), start = list.contentView.bounds.minY
            // A window that is on no screen gets no wheel, so the list is moved as a wheel without phases would do it.
            for step in 1...12 { list.contentView.scroll(to: CGPoint(x: 0, y: start + Double(step) * 20)); list.reflectScrolledClipView(list.contentView); try await hand.settle(0.016) }
            try await hand.settle(0.4)
            let moved = list.contentView.bounds.minY
            #expect(abs(moved - start) > 100, "The wheel moves them from \(start) to \(moved)")
            try await hand.settle(2.6)
            #expect(abs(list.contentView.bounds.minY - moved) < 1, "A new line began, and they stay: \(list.contentView.bounds.minY)")
            try hand.picture("words-scrolled")
            try await hand.settle(2.6)
            #expect(abs(list.contentView.bounds.minY - moved) > 60, "After four seconds they are back: \(list.contentView.bounds.minY)")
        }

        @Test func hovering() async throws {
            defer { TimedWords.hoveredForTests = nil }
            for (i, row) in [2, 3, 4, 6].enumerated() {
                TimedWords.hoveredForTests = row
                let (app, hand, close) = try await Self.open(.reading)
                app.player.seek(to: 14.3); app.player.pause(); try await hand.settle(1.2); try hand.picture("words-hover-\(i)")
                close()
            }
            TimedWords.hoveredForTests = nil
            let (app, hand, close) = try await Self.open(.reading)
            defer { close() }
            app.player.seek(to: 14.3); app.player.pause(); try await hand.settle(1)
            try await hand.click(CGPoint(x: 520, y: 480))
            #expect(app.player.position > 18 && app.player.isPlaying, "A click goes on from that line: \(app.player.position)")
        }

        /// The sung words glow, slightly, and only in a window that is in front.
        @Test(arguments: [CardLayout.reading, .stage]) func theSungWordsGlow(_ layout: CardLayout) async throws {
            let (app, hand, close) = try await Self.open(layout)
            defer { close() }
            app.player.seek(to: 17.4); app.player.pause(); try await hand.settle(1)
            var pictures: [NSBitmapImageRep] = []
            for isInFront in [false, true] {
                let front = DragTests.Hand(RootView().environment(app).environment(\.appearsActive, isInFront), CGSize(width: 1500, height: 800))
                defer { front.close() }
                try await front.settle(1.2); try front.picture("glow-\(layout)-\(isInFront)")
                let bitmap = try #require(front.view.bitmapImageRepForCachingDisplay(in: front.view.bounds))
                front.view.cacheDisplay(in: front.view.bounds, to: bitmap); pictures.append(bitmap)
            }
            var most = 0.0
            for x in stride(from: 0, to: pictures[0].pixelsWide * 2 / 3, by: 3) { for y in stride(from: pictures[0].pixelsHigh / 8, to: pictures[0].pixelsHigh * 3 / 4, by: 3) {
                let (a, b) = (pictures[0].colorAt(x: x, y: y), pictures[1].colorAt(x: x, y: y))
                // Beside the letters, where it was dark.
                if let a, let b, a.brightnessComponent < 0.12 { most = max(most, b.brightnessComponent - a.brightnessComponent) }
            } }
            print("GLOW", layout, most)
            // GitHub's Macs have Reduce Transparency on.
            if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { #expect(most < 0.01, "No glow with Reduce Transparency, not \(most)") }
            else { #expect(most > 0.05, "It brightens the dark beside the letters by \(most)") }
        }

        /// Words without times move evenly with the song, and a hand keeps those too.
        @Test(.enabled(if: screenIsOn, "The Mac's screen is off")) func wordsWithoutTimes() async throws {
            let (app, hand, close) = try await Self.open(.reading), timed = app.now.lyrics
            defer { app.now.lyrics = timed; close() }
            app.now.lyrics = Lyrics(lines: (1...40).map { .init(start: nil, text: "Line \($0) of a song without times") }, source: "Test")
            app.player.seek(to: 20); try await hand.settle(1)
            let list = try #require(Self.list(in: hand.view), "no list"), first = list.contentView.bounds.minY
            try hand.picture("words-untimed")
            try await hand.settle(2)
            let second = list.contentView.bounds.minY
            #expect(second > first + 10, "They move with the song: from \(first) to \(second)")
            app.player.seek(to: (app.now.track?.seconds ?? 0) - 0.5); app.player.pause(); try await hand.settle(1)
            let rest = (list.documentView?.frame.height ?? 0) - list.contentView.bounds.maxY
            #expect(abs(rest) < 40, "The end of the words meets the end of the song: \(rest) are left")
        }

        @Test func pictures() async throws {
            guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
            for layout in [CardLayout.reading, .stage] {
                let (app, hand, close) = try await Self.open(layout)
                defer { close() }
                app.player.seek(to: 1); try await hand.settle(0.6); try hand.picture("words-\(layout)-before")
                app.player.seek(to: 17.2); try await hand.settle(0.4)
                for i in 0..<10 { try await hand.settle(0.1); try hand.picture("words-\(layout)-\(i)") }
            }
        }
    }
}
