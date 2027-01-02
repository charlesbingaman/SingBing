import Commands
import LivingColor
import SwiftUI

/// Now Playing as a board of cards that somebody can arrange. The rules are in docs/design-system/CARD-EDITOR.md.
struct CardsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @FocusState private var focused: Card?

    static let space = "cards"

    var body: some View {
        let desk: CardDesk = app.cards
        GeometryReader { space in
            let size = space.size, shape = BoardShape(size), isEditing = desk.isEditing && shape.isWide, scale = isEditing ? desk.scale(size.height) : 1
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).popMenu(isRow: true, light: nil) { PopItem("Edit Cards…") { app.editCards() } }.allowsHitTesting(!isEditing).accessibilityHidden(true)
                Board(shape: shape, isEditing: isEditing, focused: $focused)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .scaleEffect(scale, anchor: .top)
                    // What is in the hand goes over the tray.
                    .zIndex(desk.landing != nil || !isStill ? 2 : 0)
                if isEditing {
                    Tray().frame(width: size.width * scale, height: CardDesk.tray).frame(width: size.width)
                        .background(alignment: .bottom) { if isStill { RoundedRectangle(DS.Radius.panel).fill(.black.opacity(0.6)) } }
                        .offset(y: size.height - CardDesk.tray).zIndex(1)
                        .transition(isStill ? .opacity : .offset(y: DS.Space.l).combined(with: .opacity))
                }
            }
            .coordinateSpace(.named(Self.space))
            .onChange(of: shape, initial: true) { _, new in
                desk.shape = new
                if !new.isWide { desk.end() }
            }
        }
        .onChange(of: isStill, initial: true) { desk.isStill = isStill }
        .onChange(of: focused) { desk.focused = focused }
        .onDisappear { if !app.showsCards { desk.end() } }
    }
}

private struct Board: View {
    let shape: BoardShape
    let isEditing: Bool
    @FocusState.Binding var focused: Card?
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let desk: CardDesk = app.cards, board = desk.preview ?? app.settings.choices.cards
        let places = shape.isWide ? board.places : board.narrowed(without: app.queueIsFolded ? [.queue] : [])
        let rows = places.values.map(\.maxY).max() ?? 0
        if rows > CardBoard.rows {
            // Packed into fewer columns they may need more room than there is.
            ScrollView {
                cards(desk, places).frame(height: shape.length(CardSize(1, rows)).height, alignment: .topLeading)
            }.ownScrollBar(outset: DS.Space.s)
        } else { cards(desk, places) }
    }

    private func cards(_ desk: CardDesk, _ places: [Card: Cells]) -> some View {
        ZStack(alignment: .topLeading) {
            if isEditing { Dots(shape: shape, places: Array(places.values)).transition(.opacity) }
            ForEach(Card.allCases.filter { places[$0] != nil && (isEditing || $0 != .queue || app.queueIsShown) || desk.held == $0 }) { card in
                let cells = places[card] ?? Cells(0, 0, desk.size), frame = shape.frame(cells), tile = desk.tile(of: card, frame.size)
                CardView(card: card, cells: cells, frame: frame, isEditing: isEditing, isHeld: desk.held == card, isSizing: desk.held == card && desk.isSizing, isTile: desk.held == card && desk.isTile, focused: $focused)
                    .zIndex(desk.held == card || desk.landing == card ? 2 : 0)
                    // On its way to the tray and from there. One that is let go over the tray is as small as its tile already.
                    .transition(isStill || !isEditing ? .opacity : desk.held == card ? .asymmetric(insertion: .identity, removal: .opacity) :
                        .modifier(active: InTray(way: CGSize(width: tile.offset.width - frame.minX, height: tile.offset.height - frame.minY), scale: tile.scale, light: 0), identity: InTray(way: .zero, scale: 1, light: 1)))
            }
            if let slot = desk.slot { Slot(isBlocked: desk.isBlocked).frame(width: shape.frame(slot).width, height: shape.frame(slot).height).offset(x: shape.frame(slot).minX, y: shape.frame(slot).minY).zIndex(1).transition(.opacity) }
            if places.isEmpty, desk.held == nil {
                Group {
                    if isEditing { Text("Drag a card here").font(DS.Font.body).foregroundStyle(DS.Ink.tertiary) } else {
                        HStack(spacing: DS.Space.s) {
                            Text("No cards.").font(DS.Font.body).foregroundStyle(DS.Ink.tertiary)
                            ActionButton(title: "Edit cards…", isQuiet: true, isOn: true) { app.editCards() }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct InTray: ViewModifier {
    let way: CGSize
    let scale, light: Double
    func body(content: Content) -> some View { content.scaleEffect(scale).offset(way).opacity(light) }
}

/// The grid: a dot where four cells meet. None shows through a card.
private struct Dots: View {
    let shape: BoardShape
    let places: [Cells]
    var body: some View {
        Canvas { context, _ in
            let gap = BoardShape.gap
            for x in 0...CardBoard.columns {
                for y in 0...CardBoard.rows where !places.contains(where: { $0.x < x && x < $0.maxX && $0.y < y && y < $0.maxY }) {
                    let middle = CGPoint(x: Double(x) * (shape.cell.width + gap) + gap / 2, y: Double(y) * (shape.cell.height + gap) + gap / 2)
                    context.fill(Path(ellipseIn: CGRect(x: middle.x - 1.5, y: middle.y - 1.5, width: 3, height: 3)), with: .color(DS.Ink.line))
                }
            }
        }
        .padding(-BoardShape.gap).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Where the card would land.
private struct Slot: View {
    let isBlocked: Bool
    var body: some View {
        RoundedRectangle(DS.Radius.panel).fill(isBlocked ? .clear : DS.Ink.fillFaint)
            .overlay(RoundedRectangle(DS.Radius.panel).strokeBorder(isBlocked ? DS.Ink.warn : DS.Ink.off, lineWidth: 2))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: One card

private struct CardView: View {
    let card: Card
    let cells: Cells
    let frame: CGRect
    let isEditing: Bool
    // Told from outside, so that a card that is just leaving stays as it was.
    let isHeld, isSizing, isTile: Bool
    @FocusState.Binding var focused: Card?
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let desk: CardDesk = app.cards, isLifted = isHeld && !isSizing, mine = app.settings.choices.cards.places[card]?.size
        // While it is sized, lists and words keep the layout they have, and get the new one when it is let go.
        let fixed = isSizing && !card.grows ? desk.shape.length(mine ?? cells.size) : card.grows ? nil : frame.size
        // The board is drawn smaller, the tile and the handles are not.
        let whole = isEditing ? 1 / desk.scale(desk.shape.size.height) : 1
        let small = CGSize(width: CardDesk.tile.width * whole, height: CardDesk.tile.height * whole), radius = isTile ? DS.Radius.row * whole : DS.Radius.panel
        CardFace(card: card, size: mine ?? cells.size)
            .frame(width: fixed?.width, height: fixed?.height, alignment: .topLeading).animation(nil, value: fixed)
            .allowsHitTesting(!isEditing).covered(isEditing)
            .opacity(isTile ? 0 : isEditing && !isLifted ? 0.62 : 1)
            .modifier(Length(isSizing: isSizing, size: frame.size))
            .scaleEffect(isTile ? small.width / max(frame.width, 1) : 1)
            .frame(width: isSizing ? nil : isTile ? small.width : frame.width, height: isSizing ? nil : isTile ? small.height : frame.height)
            .clipShape(Cut(isOn: isLifted, radius: radius))
            .overlay { if isTile { TileFace(card: card).scaleEffect(whole).transition(.opacity) } }
            .modifier(Ground(card: card, isLifted: isLifted, isTile: isTile, radius: radius))
            .overlay { if isEditing { Handles(card: card, cells: cells, whole: whole, isTile: isTile, focused: $focused).transition(.opacity) } }
            .scaleEffect(isLifted && !isTile && !isStill && frame.width <= 600 ? Self.lifted : 1)
            .modifier(Lifts(card: card, full: frame.size, small: small, up: isLifted ? 1 : 0, tile: isTile ? 1 : 0, x: frame.minX, y: frame.minY))
    }
    static let lifted = 1.03
}
private extension Card {
    /// Pictures and large letters follow the hand at once.
    var grows: Bool { switch self { case .cover, .song, .visualizer, .clock: true; case .words, .credits, .queue: false } }
}

/// Follows the corner while it is sized. Apart, so that only this is laid out for each movement.
private struct Length: ViewModifier {
    let isSizing: Bool
    let size: CGSize
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        let now = isSizing ? app.cards.length : size
        content.frame(width: max(now.width, 1), height: max(now.height, 1), alignment: .topLeading).clipShape(Cut(isOn: isSizing, radius: DS.Radius.panel))
    }
}
private struct Cut: Shape {
    let isOn: Bool
    var radius: Double
    var animatableData: Double { get { radius } set { radius = newValue } }
    func path(in rect: CGRect) -> Path { isOn ? RoundedRectangle(radius).path(in: rect) : Path(rect.insetBy(dx: -200, dy: -200)) }
}
/// Under the pointer while it is lifted, in its cells otherwise, and on its way between them. The pointer moves it at once, while
/// it still grows, shrinks or settles.
private struct Lifts: ViewModifier, Animatable {
    let card: Card
    let full, small: CGSize
    /// From 0 to 1: lifted, and as small as a tile.
    var up, tile: Double
    var x, y: Double
    @Environment(AppModel.self) private var app
    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(up, tile), .init(x, y)) }
        set { (up, tile, x, y) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }
    func body(content: Content) -> some View {
        let now = now
        content.offset(x: now.x, y: now.y)
    }
    private var now: CGPoint {
        guard up != 0, let hand = app.cards.hands[card] else { return CGPoint(x: x, y: y) }
        let card = hand.corner(full, isTile: false), small = hand.corner(small, isTile: true)
        let held = CGPoint(x: card.x + (small.x - card.x) * tile, y: card.y + (small.y - card.y) * tile)
        return CGPoint(x: x + (held.x - x) * up, y: y + (held.y - y) * up)
    }
}
/// The glass, and the opaque ground of what is in the hand.
private struct Ground: ViewModifier {
    let card: Card
    let isLifted, isTile: Bool
    let radius: Double
    func body(content: Content) -> some View {
        // The cover has no ground of its own: in the hand it is the picture alone.
        let isPicture = card == .cover && !isTile
        Group { if card.hasGlass { content.glassPanel(radius) } else { content } }
            .background {
                let shape = Outline(isSquare: isPicture, radius: radius)
                shape.fill(isPicture ? .black : DS.Ink.solid).overlay(shape.fill(isPicture ? .clear : DS.Ink.fill)).overlay(shape.edge(DS.Ink.edge))
                    .shadow(color: .black.opacity(0.55), radius: 14, y: 12).opacity(isLifted ? 1 : 0)
            }
    }
}
/// A card, or only the square picture at its upper left corner.
private struct Outline: Shape {
    var isSquare = false
    var radius = DS.Radius.panel
    var animatableData: Double { get { radius } set { radius = newValue } }
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return RoundedRectangle(radius).path(in: isSquare ? CGRect(x: rect.minX, y: rect.minY, width: side, height: side) : rect)
    }
    /// A line of 1 point, inside.
    func edge(_ color: Color) -> some View { stroke(color, lineWidth: 2).clipShape(self) }
}

/// What lies over a card while the cards are arranged: its edge, its name, the minus sign and the corner that sizes it.
private struct Handles: View {
    let card: Card
    let cells: Cells
    /// What makes up for the smaller board: names and handles keep their size.
    let whole: Double
    /// The tile has no edge, name or handles. The place that is dragged stays, or the drag would end.
    let isTile: Bool
    @FocusState.Binding var focused: Card?
    @Environment(AppModel.self) private var app
    @Environment(\.appearsActive) private var isActive
    @State private var isHovered = false

    var body: some View {
        let desk: CardDesk = app.cards, isHeld = desk.held == card, hasKeyboard = focused == card && Keyboard.shared.isUsed
        let shape = RoundedRectangle(DS.Radius.panel), space = NamedCoordinateSpace.named(CardsPage.space)
        ZStack(alignment: .topLeading) {
            shape.fill(.white.opacity(0.001)).contentShape(shape)
                .overlay(Outline(isSquare: card == .cover && isHeld && !desk.isSizing).edge(!isActive ? DS.Ink.line : isHovered ? DS.Ink.off : DS.Ink.edge).opacity(isTile ? 0 : 1))
                .onHover { isHovered = $0 }.animation(isHovered ? DS.Motion.hover : DS.Motion.hoverOut, value: isHovered)
                .pointerStyle(isHeld ? .grabActive : .grabIdle)
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: space, inputKinds: [.pointer, .indirectTouch, .pencil]).onChanged { desk.drag(card, from: $0.startLocation, to: $0.location) }.onEnded { _ in desk.drop() })
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.15, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: space, inputKinds: .directTouch))
                    .onChanged { if case .second(true, let drag?) = $0 { desk.drag(card, from: drag.startLocation, to: drag.location) } }.onEnded { _ in desk.drop() })
                .simultaneousGesture(TapGesture().onEnded { focused = card })
                .focusable().focused($focused, equals: card).focusEffectDisabled()
                .accessibilityElement().accessibilityLabel(CardDesk.words(card, cells)).accessibilityHint("Arrow keys move it, Shift and arrow keys size it, Delete removes it")
                .accessibilityActions {
                    Button("Move Left") { desk.move(card, -1, 0) }; Button("Move Right") { desk.move(card, 1, 0) }
                    Button("Move Up") { desk.move(card, 0, -1) }; Button("Move Down") { desk.move(card, 0, 1) }
                    Button("Wider") { desk.grow(card, 1, 0) }; Button("Narrower") { desk.grow(card, -1, 0) }
                    Button("Taller") { desk.grow(card, 0, 1) }; Button("Lower") { desk.grow(card, 0, -1) }
                    Button("Remove") { desk.remove(card) }
                }
            if hasKeyboard { RoundedRectangle(DS.Radius.panel + 2).stroke(.white, lineWidth: 2).padding(-3).allowsHitTesting(false) }
            // On the upper edge, so that it covers nothing that the card shows.
            Text(card.title).font(DS.Font.tag).foregroundStyle(DS.Ink.secondary).lineLimit(1).fixedSize()
                .padding(.horizontal, DS.Space.s).frame(height: 18).background(.black.opacity(0.7), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.edge, lineWidth: 1))
                .scaleEffect(whole, anchor: .topLeading).offset(x: DS.Space.n * whole, y: -12 * whole).opacity(isTile ? 0 : 1)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
            if !isHeld {
                Button { desk.remove(card) } label: { HandleLook { Image(systemName: "minus").font(.system(size: 13, weight: .bold)) } }
                    .buttonStyle(HandleStyle()).focusable(false).tip("Remove \(card.title)").accessibilityHidden(true)
                    .scaleEffect(whole).offset(x: DS.Size.touch / 2, y: -DS.Size.touch / 2).transition(.opacity)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isHeld || desk.isSizing {
                // The place that answers is larger than what is seen.
                SizeGrip().frame(width: DS.Size.touch, height: DS.Size.touch).contentShape(Rectangle())
                    .pointerStyle(.frameResize(position: .bottomTrailing))
                    .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: space).onChanged { desk.size(card, from: $0.startLocation, to: $0.location) }.onEnded { _ in desk.drop() })
                    .tip("Drag to size").accessibilityHidden(true)
                    // 6 points inside the corner.
                    .scaleEffect(whole).offset(x: DS.Size.touch / 2 - 20 * whole, y: DS.Size.touch / 2 - 20 * whole)
            }
        }
    }
}
private struct HandleLook<Content: View>: View {
    var light = 0.0
    @ViewBuilder let content: Content
    var body: some View {
        content.foregroundStyle(DS.Ink.primary).frame(width: 28, height: 28)
            .background { ZStack { Circle().fill(DS.Ink.solid); Circle().fill(.black.opacity(0.6)); Circle().fill(.white.opacity(light)) } }
            .overlay(Circle().strokeBorder(DS.Ink.edge, lineWidth: 1))
    }
}
private struct HandleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Inner(configuration: configuration) }
    private struct Inner: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovered = false
        var body: some View {
            configuration.label.overlay(Circle().fill(.white.opacity(configuration.isPressed ? 0.14 : isHovered ? 0.07 : 0)))
                .scaleEffect(configuration.isPressed ? DS.Depth.key : 1).frame(width: DS.Size.touch, height: DS.Size.touch).contentShape(Rectangle())
                .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: isHovered).animation(DS.Motion.press, value: configuration.isPressed)
        }
    }
}
/// Three dots on a diagonal.
private struct SizeGrip: View {
    @State private var isHovered = false
    var body: some View {
        HandleLook(light: isHovered ? 0.07 : 0) {
            ZStack { ForEach(-1...1, id: \.self) { Circle().frame(width: 3.5, height: 3.5).offset(x: Double($0) * 5, y: Double(-$0) * 5) } }
        }.onHover { isHovered = $0 }
    }
}

// MARK: The tray

/// The cards that are not on the board, and the two ways out.
private struct Tray: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let desk: CardDesk = app.cards, spares = app.settings.choices.cards.spares
        HStack(spacing: DS.Space.n) {
            Group {
                if spares.isEmpty { Text("Every card is on the board").font(DS.Font.body).foregroundStyle(DS.Ink.tertiary).padding(.leading, DS.Space.s) } else {
                    HStack(spacing: CardDesk.tileGap) { ForEach(spares) { Tile(card: $0).transition(.opacity) } }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, DS.Space.n)
            .background(RoundedRectangle(DS.Radius.panel).fill(DS.Ink.fill).opacity(desk.isOverTray ? 1 : 0))
            HStack(spacing: DS.Space.s) {
                let isOwn = app.settings.choices.cards != .original
                Button { desk.restore() } label: {
                    ZStack {
                        // Both are always there, so that nothing beside it moves.
                        Text("Original layout").foregroundStyle(DS.Ink.primary).opacity(desk.isArmed ? 0 : 1)
                        Text("Restore original?").foregroundStyle(DS.Ink.warn).opacity(desk.isArmed ? 1 : 0)
                    }
                    .font(DS.Font.strong).lineLimit(1).fixedSize().padding(.horizontal, 20).frame(height: DS.Size.touch)
                    .overlay(Capsule(style: .circular).strokeBorder(DS.Ink.warn, lineWidth: DS.Size.ring).opacity(desk.isArmed ? 1 : 0))
                }
                .buttonStyle(PressStyle(shape: .capsule)).disabled(!isOwn).accessibilityLabel(desk.isArmed ? "Restore original?" : "Original layout")
                .tip(isOwn ? "Put the cards back where they were at first" : "This is the original layout")
                ActionButton(title: "Done", isMain: true) { app.editCards() }
            }.padding(.trailing, 20).frame(width: CardDesk.buttons, alignment: .trailing)
        }
        .frame(maxHeight: .infinity).glassPanel()
        .accessibilityElement(children: .contain).accessibilityLabel("Cards to add")
    }
}

private struct TileFace: View {
    let card: Card
    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: card.symbol).font(.system(size: 19, weight: .medium)).frame(height: 24)
            Text(card.title).font(DS.Font.small).lineLimit(1)
        }.foregroundStyle(DS.Ink.primary).frame(width: CardDesk.tile.width, height: CardDesk.tile.height)
    }
}

private struct Tile: View {
    let card: Card
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let desk: CardDesk = app.cards, isOut = desk.held == card, space = NamedCoordinateSpace.named(CardsPage.space)
        Button { desk.add(card) } label: {
            TileFace(card: card)
        }
        .buttonStyle(PressStyle(kind: .tonal)).opacity(isOut ? 0.38 : 1)
        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: space, inputKinds: [.pointer, .indirectTouch, .pencil]).onChanged { desk.drag(card, from: $0.startLocation, to: $0.location) }.onEnded { _ in desk.drop() })
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.15, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: space, inputKinds: .directTouch))
            .onChanged { if case .second(true, let drag?) = $0 { desk.drag(card, from: drag.startLocation, to: drag.location) } }.onEnded { _ in desk.drop() })
        .keyframeAnimator(initialValue: 0.0, trigger: desk.refusals[card] ?? 0) { [isStill] view, way in view.offset(x: isStill ? 0 : way) } keyframes: { _ in
            CubicKeyframe(6, duration: 0.05); CubicKeyframe(-6, duration: 0.1); CubicKeyframe(6, duration: 0.1); CubicKeyframe(0, duration: 0.05)
        }
        .tip("Press to add it, or drag it to its place").accessibilityLabel("Add \(card.title)")
    }
}
private extension Card {
    var symbol: String {
        switch self {
        case .cover: "photo"
        case .song: "textformat"
        case .words: "text.quote"
        case .credits: "person.2"
        case .queue: "list.bullet"
        case .visualizer: "waveform"
        case .clock: "clock"
        }
    }
}
