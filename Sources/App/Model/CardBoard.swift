import Foundation

/// What can lie on the board of Now Playing. The names are saved.
enum Card: String, CaseIterable, Identifiable {
    case cover, song, words, credits, queue, visualizer, clock
    var id: Self { self }
    var title: String { rawValue.capitalized }
    /// In cells: the smallest, the size it has when it is placed first, and the largest.
    var smallest: CardSize { switch self { case .cover, .visualizer: .init(2, 2); case .song, .clock: .init(2, 1); case .words: .init(3, 2); case .credits: .init(3, 1); case .queue: .init(3, 3) } }
    var first: CardSize { switch self { case .cover, .song: .init(3, 3); case .words: .init(5, 4); case .credits: .init(5, 2); case .queue: .init(4, 6); case .visualizer: .init(4, 3); case .clock: .init(3, 2) } }
    var largest: CardSize { switch self { case .cover: .init(6, 6); case .song, .clock: .init(6, 3); case .words: .init(9, 6); case .credits: .init(6, 4); case .queue: .init(5, 6); case .visualizer: .init(12, 6) } }
    /// Cover and song stand on the page itself.
    var hasGlass: Bool { self != .cover && self != .song }

    func fitting(_ size: CardSize) -> CardSize { CardSize(min(max(size.width, smallest.width), largest.width), min(max(size.height, smallest.height), largest.height)) }
    /// The sizes that it may come in, from the first one down to the smallest.
    var sizesToTry: [CardSize] {
        let shape = Double(first.width) / Double(first.height)
        func stretch(_ size: CardSize) -> Double { abs(log(Double(size.width) / Double(size.height) / shape)) }
        return (smallest.width...first.width).flatMap { width in (smallest.height...first.height).map { CardSize(width, $0) } }
            .sorted { ($1.width * $1.height, stretch($0)) < ($0.width * $0.height, stretch($1)) }
    }
}

struct CardSize: Codable, Hashable {
    var width, height: Int
    init(_ width: Int, _ height: Int) { (self.width, self.height) = (width, height) }
}

/// A piece of the board, counted in cells from the upper left corner.
struct Cells: Codable, Hashable {
    var x, y: Int
    var size: CardSize
    init(_ x: Int, _ y: Int, _ size: CardSize) { (self.x, self.y, self.size) = (x, y, size) }
    init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) { self.init(x, y, CardSize(width, height)) }
    var maxX: Int { x + size.width }
    var maxY: Int { y + size.height }
    func overlaps(_ other: Cells) -> Bool { x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY }
    func contains(_ other: Cells) -> Bool { x <= other.x && y <= other.y && maxX >= other.maxX && maxY >= other.maxY }
    func isInside(_ width: Int, _ height: Int) -> Bool { x >= 0 && y >= 0 && maxX <= width && maxY <= height }
    /// In the order that somebody reads.
    static func isBefore(_ a: Cells, _ b: Cells) -> Bool { (a.y, a.x) < (b.y, b.x) }
}

/// The cards of Now Playing and where they lie. They never overlap and never leave the board, whatever is done.
struct CardBoard: Equatable {
    static let columns = 12, rows = 6
    private(set) var places: [Card: Cells]

    static let original = CardBoard(places: [.cover: Cells(0, 0, 3, 3), .song: Cells(0, 3, 3, 3), .words: Cells(3, 0, 5, 4), .credits: Cells(3, 4, 5, 2), .queue: Cells(8, 0, 4, 6)])
    static let empty = CardBoard(places: [:])

    private init(places: [Card: Cells]) { self.places = places }

    func has(_ card: Card) -> Bool { places[card] != nil }
    /// In reading order.
    var cards: [Card] { Self.sorted(places) }
    /// Those that are not on it, always in the same order.
    var spares: [Card] { Card.allCases.filter { places[$0] == nil } }
    private static func sorted(_ places: [Card: Cells]) -> [Card] { places.sorted { Cells.isBefore($0.value, $1.value) }.map(\.key) }

    // MARK: Changes. Each gives the board after it, or nil if it can't be done.

    /// Puts a card there, from another place on the board or from outside. What lies there changes places with it or steps aside.
    func moving(_ card: Card, to slot: Cells) -> CardBoard? {
        guard slot.isInside(Self.columns, Self.rows) else { return nil }
        var rest = places
        let old = rest.removeValue(forKey: card)
        if let old, old.size == slot.size {
            // One that is wholly covered goes where the card came from.
            for other in Self.sorted(rest) where slot.contains(rest[other]!) {
                guard let goal = Self.place(rest[other]!.size, within: old, free: rest.filter { $0.key != other }.map(\.value) + [slot]) else { continue }
                rest[other] = goal
            }
        }
        return Self.clear(slot, rest).map { var new = $0; new[card] = slot; return CardBoard(places: new) }
    }
    /// The upper left corner stays.
    func sizing(_ card: Card, to size: CardSize) -> CardBoard? {
        guard let old = places[card], card.fitting(size) == size else { return nil }
        var rest = places
        rest[card] = nil
        let new = Cells(old.x, old.y, size)
        guard new.isInside(Self.columns, Self.rows) else { return nil }
        return Self.clear(new, rest).map { var all = $0; all[card] = new; return CardBoard(places: all) }
    }
    /// In the first free place, as large as there is room for.
    func adding(_ card: Card) -> CardBoard? {
        guard places[card] == nil else { return self }
        for size in card.sizesToTry {
            if let slot = Self.place(size, within: Cells(0, 0, Self.columns, Self.rows), free: Array(places.values)) { var new = self; new.places[card] = slot; return new }
        }
        return nil
    }
    func removing(_ card: Card) -> CardBoard { var new = self; new.places[card] = nil; return new }
    /// The largest size with which a card from outside can be put anywhere, if the others step aside.
    func sizeToCarry(_ card: Card) -> CardSize? {
        card.sizesToTry.first { size in
            (0...Self.rows - size.height).contains { y in (0...Self.columns - size.width).contains { moving(card, to: Cells($0, y, size)) != nil } }
        }
    }

    private static func place(_ size: CardSize, within area: Cells, free others: [Cells]) -> Cells? {
        guard size.width <= area.size.width, size.height <= area.size.height else { return nil }
        for y in area.y...(area.maxY - size.height) {
            for x in area.x...(area.maxX - size.width) {
                let one = Cells(x, y, size)
                if !others.contains(where: one.overlaps) { return one }
            }
        }
        return nil
    }

    private enum Way: CaseIterable { case down, right, left, up }

    /// Every card under the slot steps away by the shortest way and pushes along what is behind it.
    private static func clear(_ slot: Cells, _ rest: [Card: Cells]) -> [Card: Cells]? {
        guard let blocked = sorted(rest).first(where: { slot.overlaps(rest[$0]!) }) else { return rest }
        let ways = Way.allCases.compactMap { way -> (cost: Int, places: [Card: Cells])? in
            var new = rest
            guard push(blocked, off: slot, way, slot, &new) else { return nil }
            return (new.reduce(0) { $0 + abs($1.value.x - rest[$1.key]!.x) + abs($1.value.y - rest[$1.key]!.y) }, new)
        }
        // The first of equal ones comes first, because `sorted` keeps their order.
        for way in ways.enumerated().sorted(by: { ($0.element.cost, $0.offset) < ($1.element.cost, $1.offset) }) {
            if let new = clear(slot, way.element.places) { return new }
        }
        return nil
    }
    private static func push(_ card: Card, off wall: Cells, _ way: Way, _ slot: Cells, _ places: inout [Card: Cells]) -> Bool {
        guard var cells = places[card] else { return false }
        switch way {
        case .down: cells.y = wall.maxY
        case .right: cells.x = wall.maxX
        case .left: cells.x = wall.x - cells.size.width
        case .up: cells.y = wall.y - cells.size.height
        }
        guard cells.isInside(columns, rows), !cells.overlaps(slot) else { return false }
        places[card] = cells
        for other in sorted(places) where other != card {
            if places[other]!.overlaps(cells), !push(other, off: cells, way, slot, &places) { return false }
        }
        return true
    }

    // MARK: Less room

    /// The same cards in a narrow window: with 8 columns, packed in reading order. It may have more than 6 rows.
    static let fewColumns = 8
    func narrowed(without left: Set<Card> = []) -> [Card: Cells] {
        var new: [Card: Cells] = [:]
        for card in cards where !left.contains(card) {
            let size = places[card]!.size
            let width = min(max(Int((Double(size.width) * Double(Self.fewColumns) / Double(Self.columns)).rounded()), card.smallest.width), Self.fewColumns)
            new[card] = Self.place(CardSize(width, size.height), within: Cells(0, 0, Self.fewColumns, 100), free: Array(new.values))
        }
        return new
    }
}

extension CardBoard: Codable {
    /// A card that this version doesn't know is left out, and so is one that lies where it can't.
    init(from decoder: any Decoder) throws {
        let saved = try decoder.singleValueContainer().decode([String: Cells].self)
        var places: [Card: Cells] = [:]
        for card in Card.allCases {
            guard let cells = saved[card.rawValue], card.fitting(cells.size) == cells.size, cells.isInside(Self.columns, Self.rows), !places.values.contains(where: cells.overlaps) else { continue }
            places[card] = cells
        }
        self.init(places: places)
    }
    func encode(to encoder: any Encoder) throws {
        var all = encoder.singleValueContainer()
        try all.encode(Dictionary(uniqueKeysWithValues: places.map { ($0.key.rawValue, $0.value) }))
    }
}

/// The board in points.
struct BoardShape: Equatable {
    static let gap = DS.Space.n, leastWidth = 76.0, leastHeight = 72.0
    let size: CGSize
    /// Large enough for all 12 columns. Only then it can be edited.
    let isWide: Bool
    let cell: CGSize
    init(_ size: CGSize) {
        self.size = size
        func part(_ length: Double, _ count: Int) -> Double { max((length - Double(count - 1) * Self.gap) / Double(count), 1) }
        let wide = CGSize(width: part(size.width, CardBoard.columns), height: part(size.height, CardBoard.rows))
        isWide = wide.width >= Self.leastWidth && wide.height >= Self.leastHeight
        cell = CGSize(width: isWide ? wide.width : part(size.width, CardBoard.fewColumns), height: wide.height)
    }
    func length(_ size: CardSize) -> CGSize {
        CGSize(width: Double(size.width) * (cell.width + Self.gap) - Self.gap, height: Double(size.height) * (cell.height + Self.gap) - Self.gap)
    }
    func frame(_ cells: Cells) -> CGRect {
        CGRect(origin: CGPoint(x: Double(cells.x) * (cell.width + Self.gap), y: Double(cells.y) * (cell.height + Self.gap)), size: length(cells.size))
    }
    /// The place for a card whose upper left corner is there.
    func cells(at corner: CGPoint, _ size: CardSize) -> Cells {
        let x = Int((corner.x / (cell.width + Self.gap)).rounded()), y = Int((corner.y / (cell.height + Self.gap)).rounded())
        return Cells(min(max(x, 0), CardBoard.columns - size.width), min(max(y, 0), CardBoard.rows - size.height), size)
    }
    /// The size in cells that is nearest to this one in points.
    func size(near length: CGSize) -> CardSize {
        CardSize(Int(((length.width + Self.gap) / (cell.width + Self.gap)).rounded()), Int(((length.height + Self.gap) / (cell.height + Self.gap)).rounded()))
    }
}
