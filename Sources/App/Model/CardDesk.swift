import AppKit
import SwiftUI

/// The card editor of Now Playing: which card is in the hand, where it would land, and how the others step aside.
/// The rules are in docs/design-system/CARD-EDITOR.md. The board itself is in the settings, and changes only when a card is let go.
@MainActor @Observable final class CardDesk {
    /// How high the tray is, and the space above it.
    static let tray = 96.0, trayGap = DS.Space.n
    static let tile = CGSize(width: 120, height: 64), tileGap = DS.Space.s

    private(set) var isEditing = false
    /// The card that is moved or sized.
    private(set) var held: Card?
    private(set) var isSizing = false
    /// Where it would lie if it were let go now.
    private(set) var slot: Cells?
    /// The others can't make room there.
    private(set) var isBlocked = false
    /// The others, as they step aside. Nil while nothing would change.
    private(set) var preview: CardBoard?
    /// The size of what is in the hand.
    private(set) var size = CardSize(1, 1)
    private(set) var isUp = false
    private(set) var isFromTray = false
    private(set) var isOverTray = false
    /// Close to the tray a card is as small as its tile there.
    private(set) var isTile = false
    /// It stays above the others until it lies in its place.
    private(set) var landing: Card?
    /// Where the pointer has a lifted card, and the size of the one that is sized, in points of the board.
    /// Only that card reads them, so the board stands still while the pointer moves.
    private(set) var hands: [Card: Hand] = [:]
    struct Hand: Equatable {
        var pointer, grip: CGPoint
        /// What a lifted card stays within.
        var room: CGRect
        /// The upper left corner of a card or a tile of this size. It is held back where it would be cut off.
        func corner(_ size: CGSize, isTile: Bool) -> CGPoint {
            let grip = isTile ? CGPoint(x: size.width / 2, y: size.height / 2) : grip
            // A lifted card is drawn a little larger.
            let room = isTile ? room : room.insetBy(dx: size.width * 0.015, dy: size.height * 0.015)
            return CGPoint(x: max(min(pointer.x - grip.x, room.maxX - size.width), room.minX), y: max(min(pointer.y - grip.y, room.maxY - size.height), room.minY))
        }
    }
    private(set) var length = CGSize.zero
    /// "Restore original?" is asked.
    private(set) var isArmed = false
    /// How often each card in the tray had to say no.
    private(set) var refusals: [Card: Int] = [:]
    /// The card that the keyboard is on.
    var focused: Card?

    // The view tells these.
    @ObservationIgnored var shape = BoardShape(.zero)
    @ObservationIgnored var isStill = false

    @ObservationIgnored private unowned let app: AppModel
    /// Before the card was taken.
    @ObservationIgnored private var start = CardBoard.original
    @ObservationIgnored private var home: Cells?
    @ObservationIgnored private var grip = CGPoint.zero
    /// Taken so close to the tray that only the tray itself makes it a tile.
    @ObservationIgnored private var isTakenLow = false
    /// This drag was given up, or began where nothing can be taken.
    @ObservationIgnored private var isIgnored = false
    @ObservationIgnored private var dragEnd = -Double.infinity
    @ObservationIgnored private var flash: Task<Void, Never>?
    @ObservationIgnored private var arming: Task<Void, Never>?

    init(_ app: AppModel) { self.app = app }

    private var board: CardBoard { app.settings.choices.cards }
    private func carry(_ animation: Animation = DS.Motion.carry) -> Animation { isStill ? DS.Motion.swap : DS.Motion.calm(animation) }

    // MARK: In and out

    func begin() {
        guard !isEditing else { return }
        withAnimation(carry(DS.Motion.move)) { isEditing = true }
    }
    func end() {
        guard isEditing else { return }
        cancel()
        disarm()
        focused = nil
        withAnimation(carry(DS.Motion.move)) { isEditing = false; app.clearTray() }
    }
    /// The board gets smaller, so that the tray has room below it. Where motion is reduced, the tray lies over the board instead.
    func scale(_ height: Double) -> Double { isStill || height <= 0 ? 1 : min(0.88, (height - Self.tray - Self.trayGap) / height) }

    // MARK: Points. All of them come in the page's frame, where the board may be drawn smaller.

    private func onBoard(_ point: CGPoint) -> CGPoint {
        let scale = scale(shape.size.height), middle = shape.size.width / 2
        return CGPoint(x: (point.x - middle) / scale + middle, y: point.y / scale)
    }
    /// The bar with the cards that are not on the board.
    var trayFrame: CGRect {
        let width = shape.size.width * scale(shape.size.height)
        return CGRect(x: (shape.size.width - width) / 2, y: shape.size.height - Self.tray, width: width, height: Self.tray)
    }
    /// Its left part, without the buttons.
    static let buttons = 330.0
    /// This far above the tray a card gets small.
    static let nearTray = 40.0
    private func isOverTray(_ point: CGPoint, within reach: Double = 0) -> Bool { point.y > trayFrame.minY - reach && point.x < trayFrame.maxX - Self.buttons }
    /// A lifted card stays 8 points inside the page, also where it is a little larger than in its place, and below the top bar.
    private var room: CGRect {
        let inset = app.pageInset - DS.Space.s, size = shape.size, from = onBoard(CGPoint(x: -inset, y: -DS.Space.s)), to = onBoard(CGPoint(x: size.width + inset, y: size.height + inset))
        return CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y)
    }
    /// Where the tile of this card is in the tray, in points of the board, and how much smaller it is than the card.
    func tile(of card: Card, _ length: CGSize) -> (offset: CGSize, scale: Double) {
        let before = Card.allCases.prefix { $0 != card }.count { !board.has($0) }
        let middle = CGPoint(x: trayFrame.minX + DS.Space.n + Double(before) * (Self.tile.width + Self.tileGap) + Self.tile.width / 2, y: trayFrame.midY)
        let goal = onBoard(middle)
        return (CGSize(width: goal.x - length.width / 2, height: goal.y - length.height / 2), min(Self.tile.width / max(length.width, 1), Self.tile.height / max(length.height, 1)))
    }

    // MARK: Moving

    func drag(_ card: Card, from begin: CGPoint, to now: CGPoint) {
        if isIgnored { return }
        if held == nil { guard lift(card, at: onBoard(begin), isLow: isOverTray(begin, within: Self.nearTray)) else { isIgnored = true; return } }
        guard held == card, !isSizing else { return }
        let point = onBoard(now)
        hands[card] = Hand(pointer: point, grip: grip, room: room)
        let isTile = isOverTray(now, within: isTakenLow ? 0 : Self.nearTray)
        if isTile != self.isTile { withAnimation(isStill ? DS.Motion.swap : DS.Motion.calm(DS.Motion.swap)) { self.isTile = isTile } }
        let isOverTray = isOverTray(now)
        if isOverTray != self.isOverTray { withAnimation(carry()) { self.isOverTray = isOverTray } }
        let isOutside = isOverTray || !CGRect(origin: .zero, size: shape.size).insetBy(dx: -24, dy: -24).contains(point)
        aim(isOutside ? nil : shape.cells(at: CGPoint(x: point.x - grip.x, y: point.y - grip.y), size))
    }
    private func lift(_ card: Card, at point: CGPoint, isLow: Bool) -> Bool {
        guard isEditing, shape.isWide else { return false }
        start = board
        if let cells = board.places[card] {
            let frame = shape.frame(cells)
            (home, size, isFromTray, isTakenLow) = (cells, cells.size, false, isLow)
            grip = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        } else {
            // Nothing fits any more: it can be lifted, but every place is refused.
            size = board.sizeToCarry(card) ?? card.smallest
            let length = shape.length(size)
            (home, isFromTray, isTakenLow, isTile, grip) = (nil, true, false, true, CGPoint(x: length.width / 2, y: length.height / 2))
        }
        disarm()
        Clicks.shared.click(.stop, "cards")
        landing = card
        hands = [card: Hand(pointer: point, grip: grip, room: room)]
        withAnimation(carry()) { (held, slot, isBlocked, preview, isUp) = (card, home, false, nil, true) }
        return true
    }
    private func aim(_ new: Cells?) {
        guard let card = held, new != slot else { return }
        let after = new.flatMap { start.moving(card, to: $0) }
        if slot != nil, new != nil { Clicks.shared.click(.tick, "cards") }
        withAnimation(carry()) { (slot, isBlocked, preview) = (new, new != nil && after == nil, after) }
    }

    /// The fingers let go, of a card that was moved or sized.
    func drop() {
        isIgnored = false
        guard let card = held else { return }
        dragEnd = ProcessInfo.processInfo.systemUptime
        if isOverTray, !isFromTray { return finish("Remove \(card.title)", start.removing(card)) }
        guard !isOverTray, let preview, preview != start else { return finish(nil, nil) }
        Clicks.shared.click(.stop, "cards")
        finish((isSizing ? "Resize " : isFromTray ? "Add " : "Move ") + card.title, preview)
    }
    /// It goes back to where it was.
    func cancel() {
        guard held != nil else { return }
        isIgnored = true
        finish(nil, nil)
    }
    private func finish(_ name: String?, _ new: CardBoard?) {
        let card = held
        withAnimation(carry(), completionCriteria: .logicallyComplete) {
            if let name, let new { app.changeCards(name, new) }
            (held, isSizing, slot, isBlocked, preview, isUp, isOverTray, isTile) = (nil, false, nil, false, nil, false, false, false)
        } completion: { if self.held == nil, self.landing == card { self.landing = nil; self.isFromTray = false } }
    }

    // MARK: Sizing

    func size(_ card: Card, from begin: CGPoint, to now: CGPoint) {
        if isIgnored { return }
        if held == nil {
            guard isEditing, shape.isWide, let cells = board.places[card] else { isIgnored = true; return }
            (start, home, size, length, landing) = (board, cells, cells.size, shape.length(cells.size), card)
            disarm()
            withAnimation(carry()) { (held, isSizing, slot, isBlocked, preview) = (card, true, cells, false, nil) }
        }
        guard held == card, isSizing, let home else { return }
        let from = onBoard(begin), to = onBoard(now), old = shape.length(home.size)
        let wish = CGSize(width: old.width + to.x - from.x, height: old.height + to.y - from.y)
        resize(card, home, to: wish)
        let reached = slot?.size ?? home.size, seen = shape.length(reached)
        func can(_ width: Int, _ height: Int) -> Bool { start.sizing(card, to: CardSize(reached.width + width, reached.height + height)) != nil }
        length = CGSize(width: Self.held(wish.width, at: seen.width, canShrink: can(-1, 0), canGrow: can(1, 0)), height: Self.held(wish.height, at: seen.height, canShrink: can(0, -1), canGrow: can(0, 1)))
    }
    private func resize(_ card: Card, _ home: Cells, to wish: CGSize) {
        let old = slot?.size ?? home.size
        var near = card.fitting(shape.size(near: wish))
        near = CardSize(min(near.width, CardBoard.columns - home.x), min(near.height, CardBoard.rows - home.y))
        // One side can still go on where the other one can't.
        for size in [near, CardSize(near.width, old.height), CardSize(old.width, near.height)] where size != old {
            guard let after = start.sizing(card, to: size) else { continue }
            Clicks.shared.click(.tick, "cards")
            withAnimation(carry()) { (self.size, slot, preview) = (size, Cells(home.x, home.y, size), after) }
            return
        }
    }
    /// Where it can't go on, the corner follows 12 points further, and less and less.
    static func held(_ wish: Double, at rest: Double, canShrink: Bool, canGrow: Bool) -> Double {
        let over = wish - rest
        guard over > 0 ? !canGrow : !canShrink else { return wish }
        return rest + 12 * over / (abs(over) + 36)
    }

    // MARK: Without dragging

    /// A press on a tile in the tray.
    func add(_ card: Card) {
        // The same press has just dragged it.
        guard held == nil, ProcessInfo.processInfo.systemUptime - dragEnd > 0.25 else { return }
        disarm()
        guard let new = board.adding(card) else {
            refusals[card, default: 0] += 1
            return app.say("No room. Make a card smaller or remove one.")
        }
        withAnimation(carry(DS.Motion.move)) { app.changeCards("Add \(card.title)", new) }
    }
    func remove(_ card: Card) {
        guard held == nil, board.has(card) else { return }
        disarm()
        if focused == card { focused = nil }
        withAnimation(carry()) { app.changeCards("Remove \(card.title)", board.removing(card)) }
    }
    /// One cell, with the keyboard or VoiceOver.
    func move(_ card: Card, _ x: Int, _ y: Int) {
        guard held == nil, let old = board.places[card] else { return }
        let goal = Cells(old.x + x, old.y + y, old.size)
        step(card, "Move", board.moving(card, to: goal), old)
    }
    func grow(_ card: Card, _ width: Int, _ height: Int) {
        guard held == nil, let old = board.places[card] else { return }
        step(card, "Resize", board.sizing(card, to: CardSize(old.size.width + width, old.size.height + height)), old)
    }
    private func step(_ card: Card, _ name: String, _ new: CardBoard?, _ old: Cells) {
        disarm()
        if let new {
            withAnimation(carry()) { app.changeCards("\(name) \(card.title)", new) }
            return app.announce(Self.words(card, new.places[card] ?? old))
        }
        app.announce("No room")
        flash?.cancel()
        withAnimation(DS.Motion.hover) { (slot, isBlocked) = (old, true) }
        flash = Task {
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil, held == nil else { return }
            withAnimation(DS.Motion.hoverOut) { (slot, isBlocked) = (nil, false) }
        }
    }
    static func words(_ card: Card, _ cells: Cells) -> String { "\(card.title), \(cells.size.width) columns by \(cells.size.height) rows, column \(cells.x + 1), row \(cells.y + 1)" }

    /// The first press asks, the second one does it.
    func restore() {
        guard isArmed else {
            withAnimation(DS.Motion.hover) { isArmed = true }
            arming?.cancel()
            arming = Task { if (try? await Task.sleep(for: .seconds(4))) != nil { disarm() } }
            return
        }
        disarm()
        app.restoreCards()
    }
    private func disarm() {
        arming?.cancel()
        if isArmed { withAnimation(DS.Motion.hoverOut) { isArmed = false } }
    }

    /// Arrow keys and Delete, for the card that the keyboard is on.
    func takes(_ event: NSEvent) -> Bool {
        guard isEditing, let card = focused, board.has(card) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let way: (x: Int, y: Int)? = [123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)][event.keyCode]
        if let way, flags.isEmpty { move(card, way.x, way.y); return true }
        if let way, flags == .shift { grow(card, way.x, way.y); return true }
        if event.keyCode == 51 || event.keyCode == 117, flags.isEmpty { remove(card); return true }
        return false
    }
}

extension AppModel {
    /// The board of cards is the page that is seen.
    var showsCards: Bool { page == .nowPlaying && songView == nil && !visualizerIsFull && settings.choices.layout == .reading }

    /// Every way in and out of the card editor.
    func editCards() {
        if cards.isEditing { return cards.end() }
        withAnimation(DS.Motion.calm()) {
            if panel == .appearance { panel = nil }
            if songView != nil { songView = nil }
            if settings.choices.layout != .reading { settings.choices.layout = .reading }
        }
        if page != .nowPlaying || visualizerIsFull { perform(.showNowPlaying) }
        guard BoardShape(boardSize).isWide else { return say("Make the window larger to edit cards.") }
        cards.begin()
    }
    /// Its own name for undo, because what the others did to make room isn't worth telling.
    func changeCards(_ name: String, _ new: CardBoard) {
        cardChange = name
        settings.choices.cards = new
        cardChange = nil
    }
    func restoreCards() {
        guard settings.choices.cards != .original else { return }
        withAnimation(DS.Motion.calm()) { changeCards("Restore Original Layout", .original) }
        sayWithUndo("Original layout restored")
    }
    /// The Queue button, where the queue is a card: one that was taken off the board comes back.
    /// - Returns: false if the queue is on the board, and only has to be shown or hidden.
    func bringBackQueue() -> Bool {
        guard showsCards, !settings.choices.cards.has(.queue) else { return false }
        guard let new = settings.choices.cards.adding(.queue) else {
            say("No room for the queue. Make a card smaller or remove one.")
            return true
        }
        withAnimation(DS.Motion.calm()) { settings.choices.queueShown[.nowPlaying] = true; changeCards("Add Queue", new) }
        return true
    }
}
