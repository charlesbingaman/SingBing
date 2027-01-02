import AppKit
import Foundation
import Playback
import Shared
import SwiftUI
import Testing
@testable import SingBing

/// The rules of the board, without a window.
@Suite struct CardBoardTests {
    private func isSound(_ board: CardBoard) -> Bool {
        let all = Array(board.places)
        return all.allSatisfy { $0.value.isInside(12, 6) && $0.key.fitting($0.value.size) == $0.value.size }
            && !all.indices.contains { i in all.indices.contains { $0 > i && all[i].value.overlaps(all[$0].value) } }
    }

    @Test func theOriginalFillsTheBoard() {
        let board = CardBoard.original
        #expect(isSound(board) && board.cards == [.cover, .words, .queue, .song, .credits] && board.spares == [.visualizer, .clock])
        #expect(board.places.values.reduce(0) { $0 + $1.size.width * $1.size.height } == 72)
    }

    @Test func oneThatIsCoveredChangesPlaces() throws {
        let new = try #require(CardBoard.original.moving(.cover, to: Cells(0, 3, 3, 3)))
        #expect(new.places[.cover] == Cells(0, 3, 3, 3) && new.places[.song] == Cells(0, 0, 3, 3))
        // Credits above the words: the words step down.
        let other = try #require(CardBoard.original.moving(.credits, to: Cells(3, 0, 5, 2)))
        #expect(other.places[.words] == Cells(3, 2, 5, 4) && isSound(other))
    }

    @Test func whereNoneCanMoveNothingDoes() {
        #expect(CardBoard.original.moving(.queue, to: Cells(5, 0, 4, 6)) == nil)
        #expect(CardBoard.original.moving(.cover, to: Cells(10, 0, 3, 3)) == nil, "Outside")
        #expect(CardBoard.original.sizing(.queue, to: CardSize(5, 6)) == nil && CardBoard.original.sizing(.queue, to: CardSize(2, 6)) == nil)
    }

    @Test func sizingPushesTheOthers() throws {
        let board = CardBoard.original.removing(.credits)
        let new = try #require(board.sizing(.cover, to: CardSize(3, 2))?.sizing(.words, to: CardSize(5, 6)))
        #expect(isSound(new) && new.places[.words]?.size.height == 6)
        let pushed = try #require(CardBoard.original.removing(.queue).sizing(.cover, to: CardSize(4, 3)))
        #expect(pushed.places[.words] == Cells(4, 0, 5, 4) && pushed.places[.credits] == Cells(3, 4, 5, 2), "\(pushed.places)")
    }

    @Test func addingTakesTheFirstPlace() throws {
        #expect(CardBoard.original.adding(.clock) == nil)
        let board = CardBoard.original.removing(.credits), new = try #require(board.adding(.visualizer))
        #expect(new.places[.visualizer] == Cells(3, 4, 4, 2), "As large as there is room for: \(new.places)")
        #expect(CardBoard.original.removing(.queue).adding(.queue) == .original)
        #expect(CardBoard.original.sizeToCarry(.clock) == nil && board.sizeToCarry(.clock) == CardSize(3, 2))
    }

    /// Ten thousand changes at random: whatever is done, no card overlaps, leaves the board, gets lost or has a wrong size.
    @Test func nothingBreaksIt() {
        var chance = SystemRandomNumberGenerator(), board = CardBoard.original, done = 0
        for _ in 0..<10_000 {
            let card = Card.allCases.randomElement(using: &chance)!, count = board.places.count, had = board.has(card)
            let size = board.places[card]?.size ?? card.first
            let way = Int.random(in: 0..<10)
            let new: CardBoard? = way == 0 ? board.removing(card) : way < 3 ? board.adding(card) : way < 6 ? board.sizing(card, to: CardSize(.random(in: 1...12), .random(in: 1...6))) : board.moving(card, to: Cells(.random(in: -1...11), .random(in: -1...5), size))
            guard let new else { continue }
            done += 1
            #expect(isSound(new))
            #expect(new.places.count == (way == 0 ? count - (had ? 1 : 0) : count + (had ? 0 : 1)))
            board = new
        }
        #expect(done > 1000)
    }

    @Test func savedAndReadAgain() throws {
        let board = try #require(CardBoard.original.removing(.credits).adding(.visualizer))
        var choices = Choices()
        choices.cards = board
        #expect(try JSONDecoder().decode(Choices.self, from: JSONEncoder().encode(choices)).cards == board)
        #expect(try JSONDecoder().decode(Choices.self, from: Data("{}".utf8)).cards == .original, "What an older version saved")
        let odd = #"{"cards":{"cover":{"x":0,"y":0,"size":{"width":3,"height":3}},"song":{"x":1,"y":1,"size":{"width":3,"height":3}},"queue":{"x":11,"y":0,"size":{"width":4,"height":6}},"tuner":{"x":8,"y":0,"size":{"width":2,"height":2}}}}"#
        #expect(try JSONDecoder().decode(Choices.self, from: Data(odd.utf8)).cards.cards == [.cover], "What can't lie there is left out, and the rest stays")
    }

    @Test func inANarrowWindow() {
        let shape = BoardShape(CGSize(width: 1032, height: 416)), places = CardBoard.original.narrowed()
        #expect(!shape.isWide && BoardShape(CGSize(width: 1680, height: 780)).isWide)
        #expect(places == [.cover: Cells(0, 0, 2, 3), .words: Cells(2, 0, 3, 4), .queue: Cells(5, 0, 3, 6), .song: Cells(0, 3, 2, 3), .credits: Cells(2, 4, 3, 2)])
    }

    @Test @MainActor func theCornerResists() {
        #expect(CardDesk.held(300, at: 200, canShrink: true, canGrow: true) == 300)
        let over = CardDesk.held(300, at: 200, canShrink: true, canGrow: false), far = CardDesk.held(3000, at: 200, canShrink: true, canGrow: false)
        #expect(over > 200 && over < far && far < 212)
        #expect(CardDesk.held(100, at: 200, canShrink: false, canGrow: true) > 188)
    }
}

/// The editor in its window, with the pointer and the keys. Beside the drags, because all use the one app there is.
extension DragTests {
    /// Now Playing with a paused song.
    private func open(_ size: CGSize = CGSize(width: 1728, height: 1080)) async throws -> (AppModel, Hand, () -> Void) {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        let before = app.settings.choices
        app.play(songs, from: source, at: 2)
        app.player.pause()
        (app.settings.choices.layout, app.settings.choices.cards, app.settings.choices.edge, app.panel) = (.reading, .original, .bottom, nil)
        app.settings.choices.queueShown[.nowPlaying] = true
        app.page = .nowPlaying
        let hand = Hand(app, size)
        try await hand.settle(1)
        return (app, hand, { app.cards.end(); hand.close(); app.settings.choices = before; app.panel = nil; app.page = .library })
    }
    /// A place on the board, in the window, while the cards are arranged.
    private func point(_ app: AppModel, _ cells: Cells, _ part: UnitPoint = .center, _ x: Double = 0, _ y: Double = 0) -> CGPoint {
        let frame = app.cards.shape.frame(cells), size = app.cards.shape.size, scale = app.cards.scale(size.height)
        let at = CGPoint(x: frame.minX + frame.width * part.x + x, y: frame.minY + frame.height * part.y + y)
        return CGPoint(x: app.pageInset + (at.x - size.width / 2) * scale + size.width / 2, y: DS.Space.m + DS.Size.topBar + DS.Space.n + at.y * scale)
    }
    private func tray(_ app: AppModel, _ tile: Int) -> CGPoint {
        let tray = app.cards.trayFrame
        return CGPoint(x: app.pageInset + tray.minX + DS.Space.n + (Double(tile) + 0.5) * CardDesk.tile.width + Double(tile) * CardDesk.tileGap, y: DS.Space.m + DS.Size.topBar + DS.Space.n + tray.midY)
    }

    @Test func cardsAreMovedSizedAndTakenAway() async throws {
        let (app, hand, close) = try await open()
        defer { close() }
        try hand.picture("cards-1-default")
        #expect(abs(app.boardSize.height - app.cards.shape.size.height) < 1 && abs(app.boardSize.width - app.cards.shape.size.width) < 1, "\(app.boardSize) \(app.cards.shape.size)")
        app.perform(.editCards)
        try await hand.settle(0.8)
        #expect(app.cards.isEditing && !app.commandContext.isAvailable(.toggleAppearance) && app.commandContext.title(of: .editCards) == "Done Editing Cards")
        try hand.picture("cards-2-edit")

        // Cover over the song: they change places, which is seen before it is let go.
        try await hand.pull(from: point(app, Cells(0, 0, 3, 3)), to: point(app, Cells(0, 3, 3, 3), .center, 40, -34))
        #expect(app.cards.held == .cover && app.cards.slot == Cells(0, 3, 3, 3) && app.settings.choices.cards == .original)
        try hand.picture("cards-3-swap")
        try await hand.drop()
        #expect(app.settings.choices.cards.places[.cover] == Cells(0, 3, 3, 3) && app.settings.choices.cards.places[.song] == Cells(0, 0, 3, 3))
        #expect(app.undoName == "Move Cover" && app.cards.held == nil && app.cards.landing == nil)
        app.perform(.undoQueue)
        #expect(app.settings.choices.cards == .original && app.notice?.text == "Undid moving Cover" && app.cards.isEditing)
        app.perform(.redoQueue)
        #expect(app.settings.choices.cards != .original)
        app.perform(.undoQueue)

        // The queue can't lie over the middle.
        try await hand.pull(from: point(app, Cells(8, 0, 4, 6)), to: point(app, Cells(5, 0, 4, 6), .center, 46, 0))
        #expect(app.cards.isBlocked && app.cards.preview == nil)
        try hand.picture("cards-4-blocked")
        try await hand.drop()
        #expect(app.settings.choices.cards == .original)

        // The minus sign on the credits, at their upper right corner.
        try await hand.click(point(app, Cells(3, 4, 5, 2), .topTrailing))
        #expect(!app.settings.choices.cards.has(.credits) && app.undoName == "Remove Credits")
        // The words grow into the room, held half way and at the limit.
        let corner = point(app, Cells(3, 0, 5, 4), .bottomTrailing, -20, -20)
        try await hand.pull(from: corner, to: CGPoint(x: corner.x, y: corner.y + 225))
        #expect(app.cards.isSizing && app.cards.slot == Cells(3, 0, 5, 6), "\(String(describing: app.cards.slot))")
        try hand.picture("cards-5-sizing")
        try await hand.drop()
        #expect(app.settings.choices.cards.places[.words] == Cells(3, 0, 5, 6) && app.undoName == "Resize Words")
        // Close to the tray it is small already, and its place is still shown. Further up it is a card again.
        let low = CGPoint(x: app.pageInset + app.cards.trayFrame.minX + 500, y: tray(app, 0).y - CardDesk.tray / 2 - 20)
        try await hand.pull(from: point(app, Cells(3, 0, 5, 6)), to: low)
        #expect(app.cards.isTile && !app.cards.isOverTray)
        app.cards.cancel()
        try await hand.drop()
        #expect(!app.cards.isTile && app.settings.choices.cards.has(.words))
        // Onto the tray.
        try await hand.pull(from: point(app, Cells(3, 0, 5, 6)), to: tray(app, 2))
        #expect(app.cards.isOverTray && app.cards.isTile)
        try hand.picture("cards-6-over-tray")
        try await hand.drop()
        #expect(!app.settings.choices.cards.has(.words) && app.settings.choices.cards.cards == [.cover, .queue, .song])
        try hand.picture("cards-7-tray")
        // A tile that is pressed, and one that is dragged.
        try await hand.click(tray(app, 1))
        try await hand.settle(0.5)
        #expect(app.settings.choices.cards.places[.credits] == Cells(3, 0, 5, 2), "\(app.settings.choices.cards.places)")
        try await hand.pull(from: tray(app, 1), to: point(app, Cells(4, 2, 4, 3), .center, -42, 36))
        #expect(app.cards.held == .visualizer && app.cards.slot == Cells(4, 2, 4, 3) && !app.cards.isTile, "\(String(describing: app.cards.held)) \(String(describing: app.cards.slot))")
        try hand.picture("cards-8-from-tray")
        try await hand.drop()
        #expect(app.settings.choices.cards.places[.visualizer] == Cells(4, 2, 4, 3) && app.undoName == "Add Visualizer")
        // The first press asks.
        app.cards.restore()
        try await hand.settle(0.3)
        #expect(app.cards.isArmed && app.settings.choices.cards != .original)
        try hand.picture("cards-9-armed")
        app.cards.restore()
        try await hand.settle(0.6)
        #expect(app.settings.choices.cards == .original && app.notice?.text == "Original layout restored")
        app.perform(.editCards)
        try await hand.settle(0.8)
        #expect(!app.cards.isEditing && app.commandContext.isAvailable(.toggleAppearance))
    }

    /// Wherever the pointer goes, all of the card stays in the room it has.
    @Test func aLiftedCardIsNeverCut() {
        let room = CGRect(x: -16, y: -8, width: 1200, height: 800)
        for x in stride(from: -500.0, through: 1800, by: 100) {
            for y in stride(from: -500.0, through: 1500, by: 100) {
                let hand = CardDesk.Hand(pointer: CGPoint(x: x, y: y), grip: CGPoint(x: 30, y: 200), room: room)
                for (size, isTile) in [(CGSize(width: 480, height: 700), false), (CGSize(width: 143, height: 76), true)] {
                    #expect(room.contains(CGRect(origin: hand.corner(size, isTile: isTile), size: size)))
                }
            }
        }
    }

    @Test func cardsWithTheKeys() async throws {
        let (app, hand, close) = try await open()
        defer { close() }
        app.cards.begin()
        app.cards.focused = .credits
        func press(_ key: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
            app.cards.takes(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)))
        }
        #expect(try press(126) && app.cards.isBlocked && app.settings.choices.cards == .original, "No room above")
        try await hand.settle(0.7)
        #expect(!app.cards.isBlocked && app.cards.slot == nil)
        #expect(try press(125, .shift) && app.settings.choices.cards == .original)
        #expect(try press(126, .shift) && app.settings.choices.cards.places[.credits] == Cells(3, 4, 5, 1))
        #expect(try press(125) && app.settings.choices.cards.places[.credits] == Cells(3, 5, 5, 1))
        #expect(try press(51) && !app.settings.choices.cards.has(.credits))
        #expect(try !press(51), "No card has the keyboard any more")
        #expect(app.escape() && !app.cards.isEditing)
    }

    @Test func waysInAndOut() async throws {
        let (app, hand, close) = try await open()
        defer { close() }
        for leave in [{ app.page = .library }, { app.perform(.equalizer) }, { app.perform(.layoutStage) }, { app.perform(.fullScreenVisualizer) }] as [() -> Void] {
            app.perform(.editCards)
            try await hand.settle(0.4)
            #expect(app.cards.isEditing && app.showsCards)
            leave()
            #expect(!app.cards.isEditing)
            try await hand.settle(0.3)
        }
        // From the panel, which closes first.
        app.panel = .appearance
        try await hand.settle(0.6)
        app.perform(.editCards)
        try await hand.settle(0.6)
        #expect(app.cards.isEditing && app.panel == nil && !app.visualizerIsFull)
        app.cards.end()
        // The queue's button brings back a card that was taken away, if there is room.
        app.settings.choices.cards = CardBoard.original.removing(.queue)
        #expect(!app.queueIsShown)
        app.perform(.toggleQueue)
        #expect(app.queueIsShown && app.settings.choices.cards == .original)
        // The command itself only brings a window back that is on no screen, as here.
        app.settings.choices.queueShown[.nowPlaying] = false
        #expect(!app.queueIsShown && app.settings.choices.cards == .original, "Hidden, its place stays")
    }

    @Test func cardsInASmallWindow() async throws {
        let (app, hand, close) = try await open(CGSize(width: 1080, height: 700))
        defer { close() }
        try hand.picture("cards-small")
        app.perform(.editCards)
        #expect(!app.cards.isEditing && app.notice?.text == "Make the window larger to edit cards")
    }

    /// Each card at its smallest and its largest, and the board without any, for the pictures.
    @Test func cardsInAllSizes() async throws {
        let (app, hand, close) = try await open()
        defer { close() }
        func lay(_ cards: [(Card, Cells)]) throws -> CardBoard { try cards.reduce(CardBoard.empty) { try #require($0.moving($1.0, to: $1.1)) } }
        app.settings.choices.cards = try lay([(.cover, Cells(0, 0, 2, 2)), (.song, Cells(2, 0, 2, 1)), (.words, Cells(4, 0, 3, 2)), (.credits, Cells(7, 0, 3, 1)), (.queue, Cells(0, 2, 3, 3)), (.visualizer, Cells(3, 2, 2, 2)), (.clock, Cells(10, 0, 2, 1))])
        try await hand.settle(0.8); try hand.picture("cards-smallest")
        app.settings.choices.cards = try lay([(.cover, Cells(0, 0, 6, 6)), (.song, Cells(6, 0, 6, 3)), (.clock, Cells(6, 3, 6, 3))])
        try await hand.settle(0.8); try hand.picture("cards-largest-1")
        app.settings.choices.cards = try lay([(.words, Cells(0, 0, 9, 6)), (.queue, Cells(9, 0, 3, 6))])
        try await hand.settle(0.8); try hand.picture("cards-largest-2")
        app.settings.choices.visualizer = .ribbons
        app.settings.choices.cards = try lay([(.visualizer, Cells(0, 0, 7, 4)), (.song, Cells(0, 4, 4, 2)), (.clock, Cells(4, 4, 3, 2)), (.words, Cells(7, 0, 5, 6))])
        try await hand.settle(0.8); try hand.picture("cards-own")
        app.settings.choices.cards = .empty
        try await hand.settle(0.6); try hand.picture("cards-none")
        app.cards.begin()
        try await hand.settle(0.6); try hand.picture("cards-none-edit")
        app.cards.end()
        app.settings.choices.cards = .original
        app.panel = .appearance
        try await hand.settle(0.8); try hand.picture("cards-panel")
    }
}
