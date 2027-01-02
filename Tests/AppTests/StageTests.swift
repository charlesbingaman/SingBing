import AppKit
import AVFAudio
import Commands
import LivingColor
import QuartzCore
import Shared
import SongParts
import SwiftUI
import Testing
@testable import Playback
@testable import SingBing

/// Gives each part a fixed share of the sound instead of looking for it, so that no model is needed.
struct FixedShares: PartsSplitting {
    let piece = 11 * 44100
    func split(_ sound: StereoSound) -> [StereoSound] { [Float(0.3), 0.1, 0.3, 0.3].map { share in (sound.left.map { $0 * share }, sound.right.map { $0 * share }) } }
}

@MainActor @Suite final class BodiesTests {
    private func inside() -> Bodies { let b = Bodies(); b.goInside(); run(b, 2); return b }
    private func run(_ b: Bodies, _ seconds: Double) { for i in 0..<Int(seconds * 120) { b.step(1 / 120, clock + Double(i) / 120) }; clock += seconds }
    private var clock = 0.0

    @Test func comingApartChangesNoSound() {
        let b = Bodies(); b.goInside()
        for _ in 0..<240 { b.step(1 / 120, 0); for i in 0..<4 { #expect(b.sound(i).level == 1 && b.sound(i).placing == 0) } }
        for i in 0..<4 { #expect((b.bodies[i].at - b.home(i)).size < 1) }
    }
    @Test func nearerIsLouderAndHeardFromThere() {
        let b = inside(), from = b.home(3)
        b.down(1, from, clock); b.move(1, StagePoint(160, 0), clock + 0.1); b.step(1 / 120, clock + 0.1)
        #expect(b.sound(3).level == Float(pow(10, 6.0 / 20)))
        b.move(1, StagePoint(0, 300), clock + 0.5)
        #expect(abs(abs(b.angle(3)) - 180) < 1 && b.sound(3).placing == 1 && b.decibels(3) < 0)
    }
    @Test func theEdgeIsJustAsQuietInEveryDirection() {
        let wide = StagePoint(900, 420), R = 420.0
        for way in [StagePoint(0, -1), StagePoint(0, 1), StagePoint(1, 0), StagePoint(-1, 0)] {
            #expect(abs(Bodies.decibels(way * (0.6 * R), wide)) < 0.01)
            #expect(abs(Bodies.decibels(way * (way.x == 0 ? 362 : 1.4 * R), wide) + 24) < 0.01)
        }
    }
    @Test func whatWasPlacedStaysPlaced() {
        let b = inside(), home = b.home(2)
        b.down(1, home, clock); b.move(1, home + StagePoint(0, 150), clock + 0.2); b.step(1 / 120, clock + 0.2)
        b.move(1, home, clock + 0.4); b.step(1 / 120, clock + 0.4)
        #expect(b.sound(2).placing == 1)
    }
    @Test func aFlickRemovesAndATapBringsBack() {
        let b = inside(), from = b.home(0)
        b.down(1, from, clock)
        for k in 1...6 { b.move(1, from + StagePoint(0, Double(k) * -18), clock + Double(k) * 0.008) }
        b.up(1, from + StagePoint(0, -108), clock + 0.05)
        #expect(b.isAway(0) && b.sound(0).level == 0)
        run(b, 1)
        let spark = b.bodies[0].spark
        #expect(abs(spark.y + 374) < 1)
        b.down(2, spark, clock); run(b, 2)
        #expect(!b.isAway(0) && (b.bodies[0].at - from).size < 1)
        #expect(abs(b.sound(0).level - 1) < 0.01)
    }
    @Test func holdingStillIsHeardAloneUntilItMoves() {
        let b = inside(); b.down(1, b.home(1), clock); run(b, 0.6)
        #expect(b.alone == 1 && b.sound(0).level == 0.08 && b.sound(1).level == 1)
        b.move(1, b.home(1) + StagePoint(40, 0), clock); #expect(b.alone == nil)
    }
    @Test func twoFingersHoldTwoBodies() {
        let b = inside(); b.down(1, b.home(0), clock); b.down(2, b.home(1), clock)
        b.move(1, StagePoint(-50, -200), clock + 0.1); b.move(2, StagePoint(70, 200), clock + 0.1)
        #expect(b.heldCount == 2 && b.bodies[0].at == StagePoint(-50, -200) && b.bodies[1].at == StagePoint(70, 200))
    }
    @Test func aTapOnTheBlackPutsTheSongBackExactly() {
        let b = inside(); b.down(1, b.home(2), clock); b.move(1, StagePoint(-90, 20), clock + 0.2); b.up(1, StagePoint(-90, 20), clock + 0.5)
        b.sendAway(3); run(b, 1)
        b.down(5, StagePoint(300, 300), clock); #expect(b.up(5, StagePoint(300, 300), clock + 0.1))
        run(b, 2)
        for i in 0..<4 { #expect(b.sound(i).level == 1 && b.sound(i).placing == 0 && b.bodies[i].at.size < 1) }
        #expect(!b.isMoving)
    }
    @Test func aBodyCanBeTakenByItsEnds() {
        let b = Bodies(); b.half = StagePoint(720, 380); b.goInside()
        for i in 0..<300 { b.step(1 / 120, Double(i) / 120) }
        for i in 0..<4 { let h = b.home(i); for off in [StagePoint.zero, StagePoint(110, 0), StagePoint(-110, 0), StagePoint(0, 90), StagePoint(0, -90)] { #expect(b.hit(h + off) == i) } }
        #expect(b.hit(.zero) == nil && b.hit(StagePoint(600, 300)) == nil)
    }

    /// The window gets another size, or the queue opens beside the stage.
    @Test func theFourFollowTheSizeOfTheStage() {
        let b = inside()
        b.half = StagePoint(880, 322)
        for i in 0..<4 { #expect((b.bodies[i].at - b.home(i)).size < 0.01 && b.sound(i) == .init(level: 1, angle: b.sound(i).angle, placing: 0)) }
        // Two that were placed, one nearer and one farther, sound the same from the same side.
        b.down(1, b.home(1), clock); b.move(1, StagePoint(30, 100), clock + 0.2); b.up(1, StagePoint(30, 100), clock + 0.5)
        b.down(2, b.home(2), clock); b.move(2, StagePoint(-330, 40), clock + 0.2); b.up(2, StagePoint(-330, 40), clock + 0.5)
        b.sendAway(3); run(b, 1)
        let before = (0..<4).map { (b.decibels($0), b.angle($0)) }
        b.half = StagePoint(520, 430)
        for i in 0..<3 { #expect(abs(b.decibels(i) - before[i].0) < 0.01 && abs(b.angle(i) - before[i].1) < 0.01, "\(i)") }
        #expect(abs(b.bodies[3].spark.x - (520 - 26)) < 0.01 && b.isAway(3))
        // What is held stays under its finger.
        b.down(4, b.bodies[1].at, clock); let at = b.bodies[1].at
        b.half = StagePoint(700, 400)
        #expect(b.bodies[1].at == at)
    }

    /// A page that is still being laid out is small for a moment, or has no size at all.
    @Test(arguments: [0, 1, 20, 60, 400]) func theFourFindTheirRingAfterASmallStart(_ frames: Int) {
        let b = Bodies()
        b.half = StagePoint(840, 27.5); b.goInside()
        for height in [27.5, 0, 12, 104.25, 322] { b.half = StagePoint(height == 0 ? 0 : 840, height); for _ in 0..<frames { b.step(1 / 120, 0) } }
        run(b, 2)
        for i in 0..<4 { #expect((b.bodies[i].at - b.home(i)).size < 0.5 && b.sound(i).level == 1, "\(i) at \(b.bodies[i].at)") }
    }

    /// What was left of the way back together once carried them on from their ring.
    @Test func withReducedMotionTheyStandOnTheirRingAtOnce() {
        let b = inside()
        b.goTogether(); run(b, 0.04)
        b.reduceMotion = true; b.goInside(); run(b, 2)
        for i in 0..<4 { #expect(b.bodies[i].at == b.home(i)) }
    }

    @Test func aPressShowsAtOnceAndTheShowingGivesWay() {
        let b = Bodies(); b.half = StagePoint(720, 380); b.goInside()
        var t = 0.0
        func run(_ s: Double) { for _ in 0..<Int(s * 120) { t += 1 / 120; b.step(1 / 120, t) } }
        run(2); b.showOnce(); run(1)
        #expect(b.sound(0).level > 1.9 && abs(b.bodies[0].at.size / b.home(0).size - 0.5) < 0.05)
        b.down(1, b.bodies[2].at, t); b.step(1 / 120, t)
        #expect(b.bodies[2].press == 1)
        run(1.5); b.up(1, b.bodies[2].at, t); run(1)
        #expect(abs(b.bodies[0].at.size - b.home(0).size) < 1 && b.sound(0) == .init(level: 1, angle: 0, placing: 0))
    }
}

@MainActor @Suite struct VoiceAmountTests {
    @Test func goesEvenlyForTheEar() {
        let dB = stride(from: 0.1, through: 1, by: 0.05).map { 20 * log10(Double(VoiceAmount.level($0))) }
        for (a, b) in zip(dB, dB.dropFirst()) { #expect(b > a && b - a < 3) }
        #expect(abs(dB[9] + 10.4) < 0.1 && VoiceAmount.level(0) == 0 && VoiceAmount.level(1) == 1)
        for a in [0.05, 0.3, 0.55, 0.8] { #expect(abs(VoiceAmount.amount(VoiceAmount.level(a)) - a) < 0.001) }
    }

    @Test func clicksOnceForEachLanding() {
        var time = 0.0
        let clicks = Clicks { _ in }
        var heard: [Clicks.Kind] = []
        (clicks.clock, clicks.hand, clicks.heard) = ({ time }, { true }, { heard.append($0.kind) })
        let stage = SongStage(shop: PartsShop(find: { _ in URL(filePath: "/nowhere") }, make: { FixedShares() }), storage: nil, clicks: clicks)
        stage.show(.karaoke)
        stage.takeVoice()
        func drag(_ to: Double) { time += 0.2; stage.setAmount(to) }
        drag(0.9); #expect(heard.isEmpty && stage.amount == 0.9)
        drag(0.56); #expect(heard == [.stop] && stage.amount == 0.55)
        drag(0.54); #expect(heard.count == 1 && stage.amount == 0.55, "Still on it")
        drag(0.3); drag(0.7); #expect(heard == [.stop, .stop] && stage.amount == 0.7, "Also when it is passed quickly")
        drag(0); #expect(heard.last == .edge && stage.amount == 0)
        let before = heard.count
        stage.goneOrBack(); #expect(stage.amount == 0.7)
        stage.goneOrBack(); #expect(stage.amount == 0)
        stage.jumpAmount(to: 0.55); stage.stepAmount(-0.01); #expect(stage.amount < 0.53, "A small step leads out of a stop")
        #expect(heard.count >= before)
        stage.show(nil); #expect(stage.amount == 1, "Leaving gives the whole voice back")
    }
}

@MainActor @Suite struct PartColorsTests {
    @Test func areFourThatCanBeToldApart() {
        // A strong color, a gray, a near black and a pale one.
        for accent: SIMD3<Float> in [[1, 0.37, 0.66], [0.6, 0.6, 0.6], [0.05, 0.05, 0.3], [0.95, 0.95, 0.7], [0.2, 0.9, 0.4]] {
            var scheme = Scheme.resting
            scheme.accent = accent
            let all = PartColors(scheme).all.map(PartColors.Hue.init)
            #expect(all.count == 4)
            let light = all.map(\.light)
            #expect(light.max()! - light.min()! < 0.03, "Equally light")
            for a in 1..<4 { #expect(all[a].strength > 0.05); for b in 0..<a where all[b].strength > 0.04 { #expect(PartColors.Hue.gap(all[a].hue, all[b].hue) > 42, "\(accent) \(a) \(b)") } }
        }
    }
}

extension OneApp {
    /// Karaoke and Inside the Song in the whole app, with generated songs and a splitter that needs no model.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(4))) struct StageTests {
        private static var made: AppModel?
        private func app() async throws -> AppModel {
            if let made = Self.made { return made }
            let app = try await AppTests.makeApp { FixedShares() }
            Self.made = app
            return app
        }
        private func play(_ app: AppModel) async throws {
            let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
            let (songs, source) = try #require(await app.songs(in: .album(album.id)))
            app.play(songs.filter { $0.access == .open }, from: source, at: 0)
            try await AppTests.until("a song") { app.player.current != nil && app.player.isPlaying }
        }
        private func run(_ app: AppModel, _ seconds: Double) { for i in 0..<Int(seconds * 120) { app.stage.step(1 / 120, size: CGSize(width: 1400, height: 800), at: CACurrentMediaTime() + Double(i) / 120) } }
        private func key(_ app: AppModel, _ text: String, _ code: UInt16 = 200, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            app.stage.takes(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }

        @Test func nothingIsSplitUntilItIsWanted() async throws {
            let app = try await app()
            defer { app.songView = nil }
            try await play(app)
            try await Task.sleep(for: .milliseconds(300))
            #expect(app.stage.shop.state == .idle && app.stage.shop.song == nil)
            app.perform(.karaoke)
            try await AppTests.until("the song") { app.stage.shop.state == .ready }
            #expect(app.stage.shop.isAwake && app.stage.shop.song?.isReady == true && app.stage.shop.progress == 1)
            // And after it is left, everything goes.
            app.stage.shop.stays = 0.2
            defer { app.stage.shop.stays = 30 }
            app.perform(.karaoke)
            try await AppTests.until("the end") { app.stage.shop.state == .idle }
            #expect(app.stage.shop.song == nil)
        }

        /// The queue opens beside the song views as beside the library, and the sound, the voice and the place in the song stay.
        @Test func theQueueOpensBesideTheSong() async throws {
            let app = try await app(), hand = DragTests.Hand(app, CGSize(width: 1728, height: 1000)), before = app.settings.choices.queueShown
            defer { hand.close(); app.songView = nil; app.settings.choices.queueShown = before }
            app.windowSize = CGSize(width: 1728, height: 1000)
            try await play(app)
            app.settings.choices.queueShown[.nowPlaying] = false
            app.perform(.karaoke)
            try await AppTests.until("the song") { app.stage.shop.isAwake }
            try await hand.settle(1); app.stage.jumpAmount(to: 0.3); run(app, 1)
            let wide = app.stage.room, song = app.player.current?.id
            #expect(!app.queueIsShown && app.commandContext.isAvailable(.toggleQueue))
            #expect(!app.stage.needsFrames, "The black stage is drawn again and again below the words")
            app.perform(.toggleQueue); try await hand.settle(1); run(app, 1)
            let narrow = app.stage.room, queue = AppModel.queueWidth(in: wide.width)
            #expect(app.queueIsShown && app.settings.choices.queueShown[.nowPlaying] == true, "It is the same queue as on Now Playing")
            #expect(abs(wide.width - narrow.width - queue - DS.Space.n) < 1 && narrow.minX == wide.minX && narrow.height == wide.height, "\(wide) became \(narrow)")
            #expect(app.stage.amount == 0.3 && app.player.current?.id == song && app.player.isPlaying && app.songView == .karaoke)
            app.perform(.insideTheSong); try await hand.settle(0.6); run(app, 2)
            #expect(app.stage.isApart && abs(app.stage.bodies.half.x - narrow.width / 2) < 1)
            // A body that is held stays under the finger while the stage gets wider.
            let from = app.stage.bodies.home(2); app.stage.down(1, from, 1); app.stage.move(1, from * 0.6, 1.2); run(app, 0.1)
            func seen() -> StagePoint { app.stage.bodies.bodies[2].at + StagePoint(app.stage.drawnRoom.midX, app.stage.drawnRoom.midY) }
            let held = seen()
            // The command would first bring the main window to the front, and a test has none.
            app.settings.choices.queueShown[.nowPlaying] = false; try await hand.settle(1); run(app, 1)
            #expect((seen() - held).size < 2 && abs(app.stage.drawnRoom.width - wide.width) < 1, "It went from \(held) to \(seen())")
            app.stage.up(1, from, 3)
            app.songView = .equalizer
            #expect(!app.commandContext.isAvailable(.toggleQueue))
        }

        @Test func aNewSongStaysInTheView() async throws {
            let app = try await app()
            defer { app.songView = nil }
            try await play(app)
            app.perform(.karaoke)
            try await AppTests.until("the song") { app.stage.shop.isAwake }
            app.perform(.voice(30))
            #expect(app.stage.amount == 0.3)
            let first = app.player.current
            app.perform(.next)
            try await AppTests.until("the next") { app.player.current != first && app.stage.shop.isAwake && app.stage.shop.address != nil }
            #expect(app.songView == .karaoke && app.stage.amount == 0.3)
            // Over to the other view, where the singer keeps its place, and the next song starts whole.
            app.perform(.insideTheSong)
            try await AppTests.until("it again") { app.stage.shop.isAwake }
            run(app, 1)
            #expect(app.stage.isApart)
            app.stage.bodies.sendAway(1); run(app, 0.5)
            let second = app.stage.shop.address
            app.perform(.next)
            try await AppTests.until("the third") { app.stage.shop.address != second && app.stage.shop.isAwake }
            run(app, 1.5)
            #expect(app.songView == .inside && app.stage.isApart && !app.stage.bodies.isAway(1) && app.stage.bodies.sound(1).level == 1)
        }

        @Test func keysMoveTheParts() async throws {
            let app = try await app()
            defer { app.songView = nil }
            try await play(app)
            app.perform(.insideTheSong)
            try await AppTests.until("the song") { app.stage.shop.isAwake }
            run(app, 1)
            let stage = app.stage, bodies = stage.bodies
            #expect(stage.isApart && stage.hint != nil)
            #expect(try key(app, "2") && bodies.picked == 1)
            #expect(try key(app, "=") && key(app, "=")); run(app, 1)
            #expect(abs(bodies.decibels(1) - 3) < 0.1, "\(bodies.decibels(1))")
            #expect(try key(app, "m") && bodies.isAway(1)); run(app, 1)
            #expect(stage.describe(1) == "DRUMS   GONE")
            #expect(try key(app, "m")); run(app, 1)
            #expect(!bodies.isAway(1))
            #expect(try key(app, "s") && bodies.alone == 1)
            #expect(try key(app, "\t", 48) && bodies.picked == 2 && bodies.alone == nil)
            let x = bodies.bodies[2].at.x
            #expect(try key(app, "", 124, .shift)); run(app, 1)
            #expect(abs(bodies.bodies[2].at.x - x - 96) < 2)
            #expect(try key(app, "r")); run(app, 1)
            #expect(bodies.sound(1).level == 1 && bodies.sound(2).placing == 0)
            #expect(try !key(app, "x") && !key(app, "1", 200, .command), "Everything else goes on to the app")
            // A tap on the black closes it, and a flick does not.
            stage.down(5, StagePoint(300, 250), 1); stage.up(5, StagePoint(300, 250), 1.1)
            #expect(app.songView == nil)
        }

        @Test func holdingGoesFromOneToTheOther() async throws {
            let app = try await app()
            defer { app.songView = nil }
            try await play(app)
            app.perform(.karaoke)
            try await AppTests.until("the song") { app.stage.shop.isAwake }
            app.stage.jumpAmount(to: 0)
            app.stage.down(3, StagePoint(0, -100), 1); run(app, 0.2)
            #expect(app.songView == .karaoke && app.stage.scene.hold != nil)
            run(app, 0.3)
            #expect(app.songView == .inside)
            app.stage.up(3, StagePoint(0, -100), 1.5)
            run(app, 1)
            #expect(app.stage.isApart && app.stage.bodies.isAway(0), "A voice that was gone waits at the edge")
            app.stage.bodies.bringBack(0); run(app, 1)
            #expect(app.stage.doubleTap(app.stage.bodies.bodies[0].at) && app.songView == .karaoke)
        }

        /// Real presses in the whole window: each of the four can be taken where it is drawn.
        @Test func theMouseTakesEachPart() async throws {
            let app = try await app(), hand = DragTests.Hand(app)
            defer { app.songView = nil; hand.close() }
            app.windowSize = CGSize(width: 1728, height: 1080)
            try await play(app)
            app.perform(.insideTheSong)
            try await AppTests.until("the song") { app.stage.shop.isAwake }
            try await hand.settle(1)
            let stage = app.stage, canvas = try #require(Self.canvas(in: hand.view))
            // The page begins at the window's own corner, or a little further in. On a slow Mac it finds its place late.
            var frame: CGRect { canvas.convert(canvas.bounds, to: nil) }
            var room: CGRect { stage.room }
            func run(_ seconds: Double) { for i in 0..<Int(seconds * 120) { stage.step(1 / 120, size: frame.size, at: CACurrentMediaTime() + Double(i) / 120) } }
            #expect(room.width > 900 && room.height > 500, "\(room)")
            // The voice shows once how it can be moved. Until that is over it isn't at its place.
            run(4)
            func point(_ p: StagePoint) -> CGPoint { CGPoint(x: frame.minX + room.midX + p.x, y: hand.view.bounds.height - frame.maxY + room.midY + p.y) }
            for i in 0..<4 {
                let from = stage.bodies.home(i), to = from * 0.4 + StagePoint(40, 20)
                // Only some Macs show a fault here, so the message says all of the way.
                var way: [String] = []
                func note(_ what: String) { way.append("\(what): \(stage.bodies.bodies[i].place) at \(stage.bodies.bodies[i].at), frame \(frame), room \(room), half \(stage.bodies.half), view \(hand.view.bounds.size)") }
                note("before")
                hand.send(.leftMouseDown, point(from)); note("pressed"); run(0.1); note("held")
                #expect(stage.bodies.heldCount == 1, "Body \(i) at \(from)")
                try hand.picture("inside-held-\(i)")
                for k in 1...10 { hand.send(.leftMouseDragged, point(from + (to - from) * (Double(k) / 10))); run(0.02) }
                note("moved")
                // Held still before it is let go, or it would fly on.
                try await Task.sleep(for: .milliseconds(400))
                note("waited")
                hand.send(.leftMouseUp, point(to)); note("let go"); run(1)
                #expect((stage.bodies.bodies[i].at - to).size < 30 && stage.bodies.sound(i).level > 1, "Body \(i) at \(stage.bodies.bodies[i].at), not \(to), \(stage.bodies.sound(i).level). \(way.joined(separator: "; "))")
                #expect(app.songView == .inside)
                _ = stage.takes(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15))); run(1)
            }
        }
        static func canvas(in view: NSView) -> StageCanvasView? { view as? StageCanvasView ?? view.subviews.lazy.compactMap(canvas).first }

        /// What is said about a held body lies on no other body and ends inside the stage, wherever the body is.
        @Test(arguments: [CGSize(width: 1500, height: 800), CGSize(width: 900, height: 460)]) func theReadingOfAHeldBodyIsNeverInTheWay(_ size: CGSize) async throws {
            let app = try await app()
            try await play(app)
            app.perform(.insideTheSong)
            defer { app.songView = nil }
            let stage = app.stage
            try await AppTests.until("the parts") { stage.shop.isAwake }
            stage.room = CGRect(origin: .zero, size: size)
            var time = 0.0
            func go(_ seconds: Double) { for _ in 0..<Int(seconds * 60) { time += 1 / 60; stage.step(1 / 60, size: size, at: time) } }
            go(0.5)
            #expect(stage.labels.filter { $0.ground == nil && $0.light > 0.3 }.count >= 4, "The names are there while the song opens")
            go(5)
            let middle = StagePoint(size.width / 2, size.height / 2), all = CGRect(origin: .zero, size: size)
            stage.down(1, stage.bodies.home(2), time)
            let r = min(size.width, size.height) / 2
            for way in 0..<12 {
                for far in [0.35, 0.6, 0.85] {
                    let angle = Double(way) * .pi / 6, p = StagePoint(cos(angle), sin(angle)) * (far * r)
                    stage.move(1, p, time); go(0.6)
                    let label = try #require(stage.labels.first { $0.id == 2 }), ground = try #require(label.ground)
                    let box = CGRect(x: label.at.x - ground.width / 2, y: label.at.y - ground.height / 2, width: ground.width, height: ground.height)
                    #expect(all.insetBy(dx: -1, dy: -1).contains(box), "\(label.text) at \(p)")
                    let own = middle + stage.bodies.bodies[2].at, near = StagePoint(max(0, abs(own.x - box.midX) - box.width / 2), max(0, abs(own.y - box.midY) - box.height / 2)).size
                    #expect(near > stage.bodies.reach(2) + 14, "It lies on its own ring at \(p)")
                    for i in [0, 1, 3] { #expect(!box.contains(CGPoint(x: middle.x + stage.bodies.bodies[i].at.x, y: middle.y + stage.bodies.bodies[i].at.y)), "On \(i), held at \(p)") }
                }
            }
            stage.move(1, .zero, time); go(0.6)
            #expect(stage.describe(2).hasSuffix("CENTER") && stage.spoken(2).hasSuffix("center"))
            stage.up(1, .zero, time)
        }

        /// The singer is the whole song here, so what comes out is the singer's level.
        private struct OnlyVoice: PartsSplitting {
            let piece = 11 * 44100
            func split(_ sound: StereoSound) -> [StereoSound] { let none = sound.left.map { _ in Float(0) }; return [(none, none), (none, none), (none, none), sound] }
        }

        /// Heard through the real unit: on the way from karaoke to Inside the Song and back, the voice never jumps up.
        @Test(arguments: [0, 0.3, 0.55, 0.8]) func theVoiceGoesAlongWithoutAJump(_ amount: Double) async throws {
            let app = try await app()
            try await play(app)
            var track = try #require(app.player.current)
            app.player.pause()
            track.access = .open
            let base = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: base) }
            let url = base.appending(path: "tone.wav"), format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)), frames = 44100 * 9
            let tone = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            tone.frameLength = AVAudioFrameCount(frames)
            for c in 0..<2 { for i in 0..<frames { tone.floatChannelData![c][i] = Float(sin(Double(i) * 2 * .pi / 50)) * 0.5 } }
            try { try AVAudioFile(forWriting: url, settings: format.settings).write(from: tone) }()

            let shop = PartsShop(find: { _ in url }, make: { OnlyVoice() }), stage = SongStage(shop: shop, storage: nil, clicks: Clicks { _ in })
            // Somebody who has been here often, so that nothing shows itself.
            stage.isPlaying = true
            stage.show(.karaoke)
            shop.look(track, next: nil, isWanted: true)
            try await AppTests.until("the parts") { shop.state == .ready }
            stage.jumpAmount(to: amount)

            let engine = AVAudioEngine(), player = AVAudioPlayerNode()
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            let node = try #require(shop.core.node(rate: 44100))
            engine.attach(player); engine.attach(node)
            try engine.connectNode(player, to: node, format: PartsCore.marked(44100)!)
            try engine.connectNode(node, to: engine.mainMixerNode, format: format)
            try engine.start()
            defer { engine.stop() }
            let marked = try #require(shop.core.mark(tone, url: url, seconds: 0, gain: 1, fade: 0))
            // Not the one that waits until it has been played.
            func giveIt() { player.scheduleBuffer(marked, completionHandler: nil) }
            giveIt()
            try player.playAudio()
            let block = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
            var time = 0.0
            /// Frame by frame, as the screen would ask for it. The loudest and the last block.
            func hear(_ seconds: Double) throws -> (most: Float, last: Float) {
                var most: Float = 0, last: Float = 0
                for _ in 0..<Int(seconds * 120) {
                    time += 1 / 120
                    stage.step(1 / 120, size: CGSize(width: 1400, height: 800), at: time)
                    try #require(try engine.renderOffline(367, to: block) == .success)
                    last = 0
                    for c in 0..<2 { for i in 0..<Int(block.frameLength) { last = max(last, abs(block.floatChannelData![c][i])) } }
                    last *= 2; most = max(most, last)
                }
                return (most, last)
            }
            let level = VoiceAmount.level(amount)
            #expect(abs(try hear(1).last - level) < 0.02)
            stage.show(.inside)
            let inside = try hear(1)
            #expect(inside.most < level + 0.02, "From \(level) up to \(inside.most) on the way in")
            #expect(abs(inside.last - level) < 0.03 && stage.isApart, "\(inside.last) inside, \(level) before")
            stage.show(.karaoke)
            let back = try hear(1)
            #expect(back.most < level + 0.03, "From \(level) up to \(back.most) on the way back")
            #expect(abs(back.last - level) < 0.03 && abs(stage.amount - amount) < 0.03)
        }

        /// What can't be taken apart says so, and the music goes on.
        @Test func whatCannotBeDoneSaysSo() async throws {
            let shop = PartsShop(find: { _ in URL(filePath: "/nowhere/song.wav") }, make: { FixedShares() })
            let app = try await app()
            try await play(app)
            let track = try #require(app.player.current)
            var apple = track
            apple.access = .protected
            shop.look(apple, next: nil, isWanted: true)
            #expect(shop.state == .apple && shop.address == nil)
            shop.look(track, next: nil, isWanted: true)
            try await AppTests.until("the failure") { shop.state == .failed }
            shop.tryAgain()
            #expect(shop.state == .working)
            try await AppTests.until("the second failure") { shop.state == .failed }
            let without = PartsShop(find: { _ in URL(filePath: "/nowhere/song.wav") }, make: { throw PartsTrouble.noModel })
            without.look(track, next: nil, isWanted: true)
            try await AppTests.until("the missing model") { without.state == .missing }
            without.look(track, next: nil, isWanted: false)
            #expect(app.player.isPlaying)
        }

        /// The quieter states, for looking at: a copy without the model, a song that doesn't work, no words, words without times.
        @Test func picturesOfTheRest() async throws {
            guard ProcessInfo.processInfo.environment["SINGBING_PICTURES"] != nil else { return }
            let app = try await AppTests.makeApp { throw PartsTrouble.noModel }, hand = DragTests.Hand(app)
            defer { hand.close(); app.songView = nil }
            app.windowSize = CGSize(width: 1728, height: 1080)
            try await play(app)
            app.perform(.karaoke)
            try await AppTests.until("the missing model") { app.stage.shop.state == .missing }
            try await hand.settle(0.6); try hand.picture("rest-missing-karaoke")
            app.perform(.insideTheSong); try await hand.settle(0.6); try hand.picture("rest-missing-inside")
            app.perform(.karaoke); app.player.pause(); try await hand.settle(1)
            let id = try #require(app.player.current?.id)
            app.sung.show(id, nil, length: 60); try await hand.settle(0.5); try hand.picture("rest-no-words")
            let plain = Lyrics(lines: (1...30).map { .init(start: nil, text: "Line \($0) that somebody wrote down without its time") }, source: "File")
            app.sung.show(id, plain, length: 60); try await hand.settle(1); try hand.picture("rest-plain")
            app.sung.show(id, Lyrics(lines: [.init(start: 200, text: "Later")], source: "File"), length: 260)
            app.player.seek(to: 1); try await hand.settle(0.8); try hand.picture("rest-count-in")
        }

        /// The whole window in each state, for looking at. What the graphics chip draws is laid below the rest by hand.
        @Test func pictures() async throws {
            guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"] else { return }
            let app = try await app(), press = try #require(await StagePainter.Press.shared.value), painter = StagePainter(press)
            defer { app.songView = nil; app.isFullScreen = false }
            try await play(app)
            for size in [CGSize(width: 1728, height: 1080), CGSize(width: 1080, height: 700)] {
                let hand = DragTests.Hand(app, size), stage = app.stage, small = size.width < 1200 ? "-small" : ""
                defer { hand.close() }
                app.windowSize = size
                func run(_ seconds: Double) { let all = Self.canvas(in: hand.view)?.bounds.size ?? size; for i in 0..<Int(seconds * 120) { stage.step(1 / 120, size: all, at: CACurrentMediaTime() + Double(i) / 120) } }
                func take(_ name: String) async throws {
                    try await AppTests.until("the stage") { Self.canvas(in: hand.view) != nil }
                    try await hand.settle(0.4); run(0.05); try await hand.settle(0.1)
                    let canvas = try #require(Self.canvas(in: hand.view), "\(name) \(String(describing: app.songView)) \(app.visualizerIsFull)"), frame = canvas.convert(canvas.bounds, to: nil)
                    var scene = stage.scene; scene.scale = 2
                    let light = try #require(painter.picture(stage.bodies, stage.motion, scene))
                    let bitmap = try #require(hand.view.bitmapImageRepForCachingDisplay(in: hand.view.bounds))
                    hand.view.cacheDisplay(in: hand.view.bounds, to: bitmap)
                    let whole = try #require(CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    whole.scaleBy(x: 2, y: 2)
                    if let over = bitmap.cgImage { whole.draw(over, in: CGRect(origin: .zero, size: size)) }
                    // Light is added to black, so the two can be laid over each other like this.
                    whole.setBlendMode(.lighten); whole.draw(light, in: frame)
                    let done = NSBitmapImageRep(cgImage: try #require(whole.makeImage()))
                    try #require(done.representation(using: .png, properties: [:])).write(to: URL(filePath: folder).appending(path: "stage-" + name + small + ".png"))
                }
                // A window that isn't drawn yet can miss what changes in the same moment.
                try await hand.settle(0.5)
                app.settings.choices.queueShown[.nowPlaying] = false
                app.perform(.karaoke)
                try await AppTests.until("the song") { stage.shop.isAwake }
                app.player.seek(to: 20); try await hand.settle(0.5); run(2)
                try await take("karaoke-full")
                stage.jumpAmount(to: 0.55); run(1); try await take("karaoke-guide")
                for style in VisualizerStyle.allCases { app.settings.choices.visualizer = style; try await hand.settle(0.8); try await take("karaoke-\(style)") }
                app.settings.choices.visualizer = nil
                stage.jumpAmount(to: 0); run(1); try await take("karaoke-gone")
                app.settings.choices.queueShown[.nowPlaying] = true; try await hand.settle(1); try await take("karaoke-queue")
                app.perform(.insideTheSong); try await hand.settle(0.5); run(2); try await take("inside-queue"); app.perform(.karaoke); try await hand.settle(0.5)
                app.settings.choices.queueShown[.nowPlaying] = false; try await hand.settle(1)
                app.perform(.insideTheSong); try await hand.settle(0.3); run(0.25); try await take("inside-opening")
                run(2); stage.bodies.bringBack(0); run(1); try await take("inside-apart")
                let from = stage.bodies.home(2)
                stage.down(1, from, 1); stage.move(1, from * 0.45, 1.5); run(0.2); try await take("inside-held")
                stage.up(1, from * 0.45, 2); stage.bodies.sendAway(1); run(1); stage.bodies.picked = 3; stage.scene.keyboard = true; run(0.5); try await take("inside-gone")
                app.songView = nil; try await hand.settle(0.6)
                app.page = .nowPlaying
                for layout in [CardLayout.reading, .stage, .party] { app.settings.choices.layout = layout; try await hand.settle(0.5); try hand.picture("stage-now-\(layout)" + small) }
            }
        }
    }
}
