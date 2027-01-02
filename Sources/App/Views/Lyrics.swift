import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// Knows the line that is sung. It wakes up only when the next one begins.
private struct FollowsSong: ViewModifier {
    @Binding var line: Int?
    @Environment(AppModel.self) private var app
    private struct Follow: Equatable { var clock: SongClock; var track: TrackID?; var isVisible: Bool; var lines: Int }
    func body(content: Content) -> some View {
        content.task(id: Follow(clock: app.player.clock, track: app.now.track?.id, isVisible: app.isVisible, lines: app.now.lyrics?.lines.count ?? 0)) {
            see()
            while !Task.isCancelled, app.player.clock.isRunning, app.isVisible, let next = app.now.nextLineStart(after: app.player.position) {
                try? await Task.sleep(for: .seconds(max(0.02, next - app.player.position - 0.14)))
                guard !Task.isCancelled else { return }
                see()
            }
        }
    }
    private func see() { let new = app.now.line(at: app.player.position); if new != line { line = new } }
}

/// Knows which row of the words is lit. It wakes up only when that changes.
private struct FollowsRows: ViewModifier {
    let rows: WordRows?
    @Binding var spot: WordRows.Spot
    @Environment(AppModel.self) private var app
    private struct Follow: Equatable { var clock: SongClock; var rows: WordRows?; var isVisible: Bool }
    func body(content: Content) -> some View {
        content.task(id: Follow(clock: app.player.clock, rows: rows, isVisible: app.isVisible)) {
            guard let rows else { spot = .init(); return }
            see(rows)
            while !Task.isCancelled, app.player.clock.isRunning, app.isVisible, let next = rows.next(after: app.player.position) {
                try? await Task.sleep(for: .seconds(max(0.004, next - app.player.position)), tolerance: .milliseconds(2))
                guard !Task.isCancelled else { return }
                see(rows)
            }
        }
    }
    private func see(_ rows: WordRows) { let new = rows.spot(at: app.player.position + 0.002); if new != spot { spot = new } }
}

/// Set at the size that it has while it is sung, and given the room of the smaller one. So the large line is as sharp
/// as any text, and nothing moves or breaks anew when the light gets there.
private struct Room: Layout {
    let part: Double
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(inner(proposal)) else { return .zero }
        return CGSize(width: size.width * part, height: size.height * part)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: bounds.width / part + 0.5, height: bounds.height / part + 0.5))
    }
    private func inner(_ proposal: ProposedViewSize) -> ProposedViewSize { .init(width: proposal.width.map { $0 / part }, height: nil) }
}

/// The glow of the line that is sung. It is off where the Mac or the person wants it quiet.
private struct Glow: ViewModifier {
    let isOn: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.appearsActive) private var isInFront
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    func body(content: Content) -> some View {
        let isLit = isOn && isInFront && !isOpaque && !app.settings.choices.standsStill
        content.shadow(color: scheme.accentColor.opacity(isLit ? DS.Words.glow : 0), radius: DS.Words.blur)
    }
}

/// Draws the letters up to `front`, in the accent, with a soft edge. What is not lit is left out.
private struct LitLetters: TextRenderer {
    /// How many letters are lit, over all rows.
    let front: Double
    let color: Color
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var count = 0.0
        for line in layout {
            let box = line.typographicBounds.rect, slices = line.flatMap { Array($0) }
            defer { count += Double(slices.count) }
            guard front > count, let first = slices.first else { continue }
            var inside = context
            inside.addFilter(.colorMultiply(color))
            let within = front - count
            if within < Double(slices.count) {
                let letter = slices[Int(within)].typographicBounds.rect, soft = box.height * 0.3
                let edge = letter.minX + letter.width * (within - within.rounded(.down)), from = first.typographicBounds.rect.minX
                inside.clipToLayer { layer in
                    layer.fill(Path(box.insetBy(dx: -40, dy: -10)), with: .linearGradient(Gradient(colors: [.white, .clear]), startPoint: CGPoint(x: max(edge - soft / 2, from - soft), y: 0), endPoint: CGPoint(x: edge + soft / 2, y: 0)))
                }
            }
            inside.draw(line)
        }
    }
}

/// The light on the line that is sung. It moves with the song, so it is drawn anew until the last word is lit, and no longer.
struct LitWords<Letters: View>: View {
    let row: WordRows.Row
    let text: Letters
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isFull = false
    var body: some View {
        let clock = app.player.clock
        TimelineView(.animation(paused: !clock.isRunning || !app.isVisible || isFull)) { _ in
            text.foregroundStyle(.white).textRenderer(LitLetters(front: row.lit(at: clock.seconds()), color: scheme.accentColor))
        }
        .task(id: clock) {
            isFull = false
            let rest = row.lastLight - clock.seconds() + 0.1
            guard clock.isRunning else { return }
            if rest > 0 { guard (try? await Task.sleep(for: .seconds(rest))) != nil else { return } }
            isFull = true
        }
        .modifier(Glow(isOn: true)).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A long silence: three dots that light up one by one before the singing goes on.
private struct Dots: View {
    let lit: Int, size: Double, gap: Double, rest: Double
    var body: some View {
        HStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { i in Circle().fill(.white).frame(width: size, height: size).opacity(i < lit ? 1 : rest) }
        }
        .animation(DS.Motion.select, value: lit)
        .accessibilityElement().accessibilityLabel("Instrumental")
    }
}

/// The soft shape under the line that the pointer or the keyboard is on, with the line's time.
private struct Chip: View {
    let time: Double?, isPressed: Bool, hasRing: Bool
    var body: some View {
        RoundedRectangle(DS.Radius.row).fill(isPressed ? DS.Ink.fill : DS.Ink.fillFaint)
            .overlay { if hasRing { RoundedRectangle(DS.Radius.row).strokeBorder(.white, lineWidth: 2) } }
            .overlay(alignment: .trailing) { if let time { Text(clockText(time)).font(DS.Words.time).foregroundStyle(DS.Ink.tertiary).contentTransition(.identity).padding(.trailing, DS.Words.chipSides) } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Only tells whether it is pressed. The chip and the line show it.
private struct Silent: ButtonStyle {
    let pressed: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? DS.Depth.row : 1).animation(DS.Words.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, new in pressed(new) }
    }
}

extension AppModel {
    /// The words of the playing song in the order in which they light up: by what was heard, or by the times of their lines.
    func wordRows(hasIntro: Bool = false) -> WordRows? {
        if let heard = sung.heard, now.track?.id == player.current?.id { return WordRows(heard: heard, hasIntro: hasIntro) }
        return WordRows(now.lyrics, hasIntro: hasIntro)
    }
}

/// While it is on the screen, the Mac finds out when each word is sung.
struct ShowsWords: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View { content.onAppear { app.wordViews += 1 }.onDisappear { app.wordViews -= 1 } }
}

/// The words of the song in their card.
struct LyricsView: View {
    var body: some View { Words().modifier(ShowsWords()) }
}
private struct Words: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if let rows = app.wordRows() { TimedWords(rows: rows, source: app.now.lyrics?.source ?? "").id(app.now.track?.id) }
        else if let lyrics = app.now.lyrics { PlainLyrics(lyrics: lyrics, length: app.now.track?.seconds ?? 0).id(app.now.track?.id) }
    }
}

/// Where everything is. Nothing is drawn anew when it changes.
@MainActor private final class Places {
    var rows: [Int: CGRect] = [:]
    /// How wide the words of each line are, for the chip under them.
    var widths: [Int: Double] = [:]
    var offset = 0.0, all = 0.0, seen = 0.0
    var isByHand = false
    /// Where the view itself wanted to go last, and whether it is standing still.
    var goal = 0.0, isIdle = true
    var most: Double { max(all - seen, 0) }
}

/// The words light up with the song and glide on. They stay where somebody scrolled them for a while.
struct TimedWords: View {
    let rows: WordRows, source: String
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var spot = WordRows.Spot()
    @State private var position = ScrollPosition()
    @State private var places = Places()
    /// Goes up each time somebody moves the words. Nil while they follow the song.
    @State private var moved: Int?
    /// On its way from one place to another that is too far to glide.
    @State private var isCut = false
    /// -1 while the line that is sung is above what is seen, 1 while it is below.
    @State private var away = 0
    @State private var hovered: Int?
    @State private var chip: Int?
    @State private var isPressed = false
    @State private var isMoving = false
    /// The line that the keyboard is on.
    @State private var cursor: Int?
    @FocusState private var isFocused: Bool
    private struct Wait: Equatable { var moved: Int?, isRunning: Bool }
    /// Nobody can point at a window that is on no screen.
    static var hoveredForTests: Int?

    var body: some View {
        ScrollView {
            // Not lazy: only with every height known does it glide to the right place.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.rows) { row in
                    line(row).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("words")) } action: { places.rows[row.id] = $0 }
                        .offset(y: push(row.id)).animation(isStill ? DS.Motion.still : DS.Words.light, value: spot.now)
                }
                Text("Lyrics: \(source)").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.vertical, DS.Space.l)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) { under }
            .coordinateSpace(.named("words"))
            .padding(.horizontal, DS.Words.chipSides)
            .opacity(isCut ? 0 : 1)
        }
        .ownScrollBar(outset: DS.Space.l - DS.Words.chipSides, foot: DS.Words.foot, position: $position) { touch() }
        .padding(.horizontal, -DS.Words.chipSides)
        .onScrollGeometryChange(for: [Double].self) { [$0.contentOffset.y + $0.contentInsets.top, $0.contentSize.height, $0.containerSize.height] } action: { old, new in
            (places.offset, places.all, places.seen) = (new[0], new[1], new[2])
            // Shown for the first time, or in another size.
            if old[1] != new[1] || old[2] != new[2] { if moved == nil { Task { place() } } }
            // Some wheels don't tell when they begin: it moved, and not from here.
            else if places.isIdle, abs(new[0] - old[0]) > 0.5, abs(new[0] - places.goal) > 1 { touch() }
            look()
        }
        .onScrollPhaseChange { _, phase in
            let isByHand = phase == .tracking || phase == .interacting || phase == .decelerating
            if isByHand || places.isByHand { touch() }
            (places.isByHand, places.isIdle) = (isByHand, phase == .idle)
            isMoving = phase != .idle
        }
        .onContinuousHover { phase in if case .active = phase, moved != nil { touch() } }
        .overlay(alignment: .bottom) { if away != 0, spot.now != nil { back.transition(.opacity) } }
        .animation(DS.Words.fadeBack, value: away)
        .background { keyboard }
        .modifier(FollowsRows(rows: rows, spot: $spot))
        .onAppear { if let at = Self.hoveredForTests { hovered = at } }
        .onChange(of: spot.now) { _, _ in if moved == nil { go() }; look() }
        .task(id: Wait(moved: moved, isRunning: app.player.clock.isRunning)) {
            guard moved != nil, app.player.clock.isRunning, (try? await Task.sleep(for: .seconds(DS.Words.rest))) != nil else { return }
            moved = nil
            go(DS.Words.back)
        }
        // While the words move, the chip is away.
        .task(id: [hovered, isMoving ? 1 : 0]) {
            if isMoving { withAnimation(DS.Words.chipOut) { chip = nil }; return }
            if chip == nil { guard (try? await Task.sleep(for: .seconds(DS.Words.settled))) != nil else { return }; withAnimation(DS.Motion.hover) { chip = hovered } }
            else { withAnimation(hovered == nil ? DS.Words.chipOut : isStill ? DS.Motion.still : DS.Words.light) { chip = hovered } }
        }
    }

    @ViewBuilder private func line(_ row: WordRows.Row) -> some View {
        let isNow = row.id == spot.now, isPast = row.id < (spot.now ?? -1)
        if let text = row.text {
            Button { jump(to: row) } label: {
                WordLine(row: row, text: text, isNow: isNow, isPast: isPast, isHovered: row.id == chip || isFocused && Keyboard.shared.isUsed && row.id == cursor) { places.widths[row.id] = $0 }
                    .padding(.vertical, DS.Words.gap / 2).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(Silent { isPressed = $0 }).focusable(false).pointerStyle(.link)
            .onHover { if $0 { hovered = row.id } else if hovered == row.id { hovered = nil } }
            .accessibilityHint("Plays from here").accessibilityAddTraits(isNow ? .isSelected : [])
        } else {
            Dots(lit: isNow ? spot.lit : 0, size: 8, gap: 10, rest: DS.Words.past).frame(height: DS.Words.height).padding(.vertical, DS.Words.gap / 2)
        }
    }
    /// The large line needs more room the more rows it has. What comes after it makes way, and nothing is laid out anew.
    private func push(_ id: Int) -> Double {
        guard !isStill, let now = spot.now, id > now, rows.rows[now].text != nil, let place = places.rows[now] else { return 0 }
        return (place.height - DS.Words.gap) * (DS.Words.grown - 1)
    }
    /// One chip for all lines. It glides from one to the next.
    @ViewBuilder private var under: some View {
        let isByKeys = isFocused && cursor != nil && Keyboard.shared.isUsed, at = isByKeys ? cursor : chip
        if let at, let place = places.rows[at], rows.rows.indices.contains(at) {
            let row = rows.rows[at], box = chipBox(at, place)
            Chip(time: box.hasTime ? row.start : nil, isPressed: isPressed, hasRing: isByKeys)
                .frame(width: box.width, height: (place.height - DS.Words.gap) * (at == spot.now && !isStill ? DS.Words.grown : 1) + DS.Words.chipEnds * 2)
                .offset(x: -DS.Words.chipSides, y: place.minY + push(at) + DS.Words.gap / 2 - DS.Words.chipEnds)
                .transition(.opacity)
        }
    }
    private func chipBox(_ id: Int, _ place: CGRect) -> (width: Double, hasTime: Bool) {
        let whole = place.width + DS.Words.chipSides * 2
        let words = places.widths[id, default: place.width] * (id == spot.now && !isStill ? DS.Words.grown : 1) + DS.Words.chipSides * 2
        return words + DS.Words.chipTime <= whole ? (words + DS.Words.chipTime, true) : (whole, false)
    }
    private var back: some View {
        Button { moved = nil; go(DS.Words.back) } label: {
            Label("Now", systemImage: away < 0 ? "arrow.up" : "arrow.down").font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
                .padding(.horizontal, DS.Space.n).frame(height: 32)
        }
        .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular)))).background(DS.Ink.veil, in: Capsule(style: .circular))
        .tip("Back to the line that is sung").padding(.bottom, DS.Space.m)
    }

    // MARK: Moving

    private func touch() { moved = (moved ?? 0) + 1 }
    /// Before the first line the text stands at its top.
    private func target(_ id: Int?) -> Double? {
        guard let id else { return 0 }
        let isLarge = !isStill && rows.rows[id].text != nil
        return places.rows[id].map { min(max($0.midY + (isLarge ? ($0.height - DS.Words.gap) * (DS.Words.grown - 1) / 2 : 0) - places.seen * DS.Words.place, 0), places.most) }
    }
    /// Without a movement: it was just opened, or got another size.
    private func place() { if moved == nil, let y = target(spot.now) { move(y) } }
    private func move(_ y: Double) { places.goal = y; position.scrollTo(y: y) }
    private func go(_ motion: Animation = DS.Words.glide) {
        guard let y = target(spot.now), abs(y - places.offset) > 0.5 else { return }
        if abs(y - places.offset) < places.seen { withAnimation(isStill ? DS.Words.calm : motion) { move(y) }; return }
        withAnimation(.easeOut(duration: DS.Words.cut)) { isCut = true }
        Task {
            try? await Task.sleep(for: .seconds(DS.Words.cut))
            if let y = target(spot.now) { move(y) }
            withAnimation(.easeIn(duration: DS.Words.cut)) { isCut = false }
        }
    }
    /// Is the line that is sung out of sight?
    private func look() {
        guard let now = spot.now, let place = places.rows[now] else { return }
        let new = place.maxY < places.offset + DS.Size.fade ? -1 : place.minY > places.offset + places.seen - DS.Size.fade ? 1 : 0
        if new != away { away = new }
    }
    private func jump(to row: WordRows.Row) {
        Clicks.shared.click(.stop, "lyrics")
        moved = nil
        withAnimation(DS.Words.chipOut) { chip = nil }
        app.player.seek(to: max(row.start, 0)); app.player.play()
    }

    // MARK: The keyboard

    private var keyboard: some View {
        Color.clear.focusable().focused($isFocused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in step(press.key == .upArrow ? -1 : 1); return .handled }
            .onKeyPress(keys: [.return, .space]) { _ in if let cursor { jump(to: rows.rows[cursor]) }; return .handled }
            .onChange(of: isFocused) { _, isOn in
                ListFocus.shared.isOn = isOn
                ButtonFocus.count += isOn ? 1 : -1
                cursor = isOn ? near(spot.now ?? 0) : nil
                if isOn { touch() }
            }
            .onChange(of: ListFocus.shared.taken) { isFocused = false }
            .onDisappear { if isFocused { ListFocus.shared.isOn = false; ButtonFocus.count -= 1 } }
            .accessibilityElement().accessibilityLabel("Lyrics").accessibilityValue((cursor ?? spot.now).flatMap { rows.rows[$0].text } ?? "")
            .accessibilityHint("The arrow keys choose a line, Return plays from there")
    }
    /// The row itself, or the line before it if it is a pause.
    private func near(_ id: Int) -> Int? { rows.rows.last { $0.id <= id && $0.text != nil }?.id ?? rows.rows.first { $0.text != nil }?.id }
    private func step(_ way: Int) {
        guard let now = cursor, let new = way > 0 ? rows.rows.first(where: { $0.id > now && $0.text != nil }) : rows.rows.last(where: { $0.id < now && $0.text != nil }) else { return }
        Keyboard.shared.isUsed = true
        withAnimation(isStill ? DS.Motion.still : DS.Words.light) { cursor = new.id }
        touch()
        guard let place = places.rows[new.id] else { return }
        let edge = DS.Words.foot, top = place.minY - edge, foot = place.maxY + edge - places.seen
        let y = min(max(top < places.offset ? top : foot > places.offset ? foot : places.offset, 0), places.most)
        if y != places.offset { withAnimation(isStill ? DS.Words.calm : DS.Words.glide) { move(y) } }
    }
}

/// One line of the card: dim when it was sung, half lit when it is still to come, and large and bright in between.
private struct WordLine: View {
    let row: WordRows.Row, text: String, isNow: Bool, isPast: Bool, isHovered: Bool
    /// Hears how wide the words are.
    let measured: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let strong = contrast == .increased, rest = isPast ? (strong ? 0.6 : DS.Words.past) : (strong ? 0.9 : DS.Words.coming)
        let ink = isNow ? (strong ? 0.9 : DS.Words.coming) : isHovered ? 0.82 : rest
        Group {
            if isStill {
                // In bold instead of larger. The bold words decide where the lines break.
                words(DS.Words.size, isHeavy: true).opacity(isNow ? ink : 0).overlay(alignment: .topLeading) { light(DS.Words.size, isHeavy: true) }.overlay(alignment: .topLeading) { words(DS.Words.size).opacity(isNow ? 0 : ink) }
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { measured($0) }
            } else {
                Widened { Room(part: 1 / DS.Words.grown) { words(DS.Words.size * DS.Words.grown).opacity(ink).overlay(alignment: .topLeading) { light(DS.Words.size * DS.Words.grown) }.scaleEffect(isNow ? 1 : 1 / DS.Words.grown, anchor: .topLeading) }.onGeometryChange(for: Double.self) { $0.size.width } action: { measured($0) } }
            }
        }
        .animation(isStill ? DS.Motion.still : isNow ? DS.Words.light : DS.Words.dim, value: isNow)
        .animation(DS.Motion.hover, value: isHovered)
        .accessibilityElement().accessibilityLabel(text)
    }
    private func letters(_ size: Double, _ isHeavy: Bool) -> some View { Text(text).font(DS.Words.font(size, isHeavy: isHeavy)).lineHeight(.exact(points: size * DS.Words.height / DS.Words.size)) }
    private func words(_ size: Double, isHeavy: Bool = false) -> some View {
        letters(size, isHeavy).multilineTextAlignment(.leading).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func light(_ size: Double, isHeavy: Bool = false) -> some View {
        if isNow { LitWords(row: row, text: letters(size, isHeavy)).transition(.opacity) }
    }
}

/// Breaks its lines at 80 percent of the width, so that the large line fits, or at a width of its own. In the first case it
/// takes the whole width: if it were as wide as its words and offered that width again, it would take 80 percent of it
/// once more, break into more lines than it has room for, and lie over the next one.
private struct Widened: Layout {
    var width: Double?
    private func inner(_ whole: CGFloat?) -> ProposedViewSize { .init(width: width.map { CGFloat($0) } ?? whole.map { $0 * DS.Words.width }, height: nil) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let size = subviews.first?.sizeThatFits(inner(proposal.width)) else { return .zero }
        guard width == nil, let whole = proposal.width, whole.isFinite else { return size }
        return CGSize(width: whole, height: size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews.first?.place(at: bounds.origin, proposal: inner(bounds.width)) }
}

/// Words without times move up evenly with the song, so that both end together.
private struct PlainLyrics: View {
    let lyrics: Lyrics, length: Double
    @Environment(AppModel.self) private var app
    @State private var position = ScrollPosition()
    @State private var places = Places()
    @State private var moved: Int?
    private struct Move: Equatable { var clock: SongClock, moved: Int?, isVisible: Bool, all: Double }
    @State private var all = 0.0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Words.gap) {
                Text("These words are not timed to the song.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.text.isEmpty ? " " : line.text).font(DS.Words.untimed).lineHeight(.exact(points: 38)).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text("Lyrics: \(lyrics.source)").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.vertical, DS.Space.l)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .ownScrollBar(outset: DS.Space.l, foot: DS.Words.foot, position: $position) { touch() }
        .onScrollGeometryChange(for: [Double].self) { [$0.contentOffset.y + $0.contentInsets.top, $0.contentSize.height, $0.containerSize.height] } action: { _, new in
            (places.offset, places.all, places.seen) = (new[0], new[1], new[2])
            if all != places.most { all = places.most }
        }
        .onScrollPhaseChange { _, phase in
            let isByHand = phase == .tracking || phase == .interacting || phase == .decelerating
            if isByHand || places.isByHand { touch() }
            places.isByHand = isByHand
        }
        .onContinuousHover { phase in if case .active = phase, moved != nil { touch() } }
        .task(id: Move(clock: app.player.clock, moved: moved, isVisible: app.isVisible, all: all)) {
            if moved != nil {
                guard app.player.clock.isRunning, (try? await Task.sleep(for: .seconds(DS.Words.rest))) != nil else { return }
                moved = nil
                return
            }
            guard length > 0, all > 1 else { return }
            // Catches up first, and then goes on evenly.
            if abs(place(0) - places.offset) > 4 {
                withAnimation(DS.Words.back) { position.scrollTo(y: place(0.7)) }
                guard (try? await Task.sleep(for: .seconds(0.7))) != nil else { return }
            }
            while app.player.clock.isRunning, app.isVisible, !Task.isCancelled {
                withAnimation(.linear(duration: 1)) { position.scrollTo(y: place(1)) }
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            }
        }
    }
    private func touch() { moved = (moved ?? 0) + 1 }
    private func place(_ later: Double) -> Double { min(max((app.player.position + later) / length, 0), 1) * places.most }
}

/// For the stage: the line that is sung, the one before it and the one after it. They move up one place together.
struct StageLyrics: View {
    let width: Double
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var spot = WordRows.Spot()
    @State private var sizes: [Int: CGSize] = [:]
    @State private var hovered: Int?
    @State private var isPressed = false
    /// Goes up at a jump in the song, so that the three lines fade over instead of moving.
    @State private var cuts = 0
    private static let row = DS.Words.stageHeight, quiet = DS.Words.stageQuiet
    /// The line before has room for two rows, too. One row stands right above the line that is sung.
    private static var top: Double { row * quiet * 2 + DS.Words.above }

    var body: some View {
        if let rows = app.wordRows(hasIntro: true) {
            ZStack(alignment: .topLeading) {
                lines(rows.rows).id(cuts).transition(.opacity)
            }
            // Room for two rows of each, so that the title and the line that is sung stay where they are.
            .frame(width: width, height: Self.top + Self.row * 2 + DS.Words.below + Self.row * Self.quiet * 2, alignment: .topLeading)
            .background(alignment: .topLeading) {
                let field = field(rows.rows)
                WordsField().frame(width: field.width, height: field.height).offset(x: field.minX, y: field.minY).animation(DS.Words.fieldGlide, value: field)
            }
            .opacity(spot.isOver ? 0 : 1).animation(DS.Words.leave, value: spot.isOver)
            .padding(.bottom, DS.Words.stageFoot)
            .modifier(FollowsRows(rows: rows, spot: Binding { spot } set: { new in
                let isNext = new.now == spot.now.map { $0 + 1 } || new.now == spot.now
                if isNext { withAnimation(isStill ? DS.Motion.still : DS.Words.light) { spot = new } }
                else { withAnimation(.easeInOut(duration: DS.Words.cut * 2)) { spot = new; cuts += 1 } }
            }))
            .onChange(of: app.now.track?.id) { sizes = [:] }
        }
    }
    /// Where it is dark behind the words. It follows the lines that are there, not the room for them.
    private func field(_ rows: [WordRows.Row]) -> CGRect {
        let now = spot.now ?? 0
        func size(_ i: Int) -> CGSize {
            guard rows.indices.contains(i) else { return .zero }
            let whole = rows[i].text == nil ? CGSize(width: 54, height: Self.row) : sizes[i] ?? CGSize(width: 0, height: Self.row), part = i == now ? 1 : Self.quiet
            return CGSize(width: whole.width * part, height: whole.height * part)
        }
        let first = now > 0 ? Self.top - DS.Words.above - before(rows) : Self.top, after = size(now + 1).height
        let last = Self.top + size(now).height + (after > 0 ? DS.Words.below + after : 0)
        let wide = max((now - 1...now + 1).map { size($0).width }.max() ?? 0, 0) + DS.Words.fieldSides * 2
        return CGRect(x: -DS.Words.fieldSides, y: first - DS.Words.fieldEnds, width: max(wide, DS.Words.fieldLeast), height: last - first + DS.Words.fieldEnds * 2)
    }
    /// How tall the line before is as it is drawn.
    private func before(_ rows: [WordRows.Row]) -> Double {
        let i = (spot.now ?? 0) - 1
        return Self.quiet * (rows.indices.contains(i) && rows[i].text != nil ? sizes[i].map { Double($0.height) } ?? Self.row : Self.row)
    }
    private func lines(_ rows: [WordRows.Row]) -> some View {
        let now = spot.now ?? 0, shown = (max(now - 1, 0)...(now + 1)).filter(rows.indices.contains)
        return ZStack(alignment: .topLeading) {
            ForEach(shown, id: \.self) { i in
                let isNow = i == now
                Group {
                    if let text = rows[i].text {
                        StageLine(row: rows[i], text: text, role: i - now, width: width, isHovered: hovered == i, isPressed: isPressed) { sizes[i] = $0 } hover: { hovered = $0 ? i : hovered == i ? nil : hovered } press: { isPressed = $0 } jump: {
                            Clicks.shared.click(.stop, "lyrics"); hovered = nil
                            app.player.seek(to: max(rows[i].start, 0)); app.player.play()
                        }
                    } else {
                        Dots(lit: isNow ? spot.lit : 0, size: 10, gap: 12, rest: DS.Words.before).scaleEffect(isNow ? 1 : Self.quiet, anchor: .topLeading)
                            .frame(height: isNow ? Self.row : Self.row * Self.quiet).shadow(color: .black.opacity(0.6), radius: 14)
                    }
                }
                .offset(y: i < now ? Self.top - DS.Words.above - before(rows) : isNow ? Self.top : Self.top + (rows[now].text == nil ? Self.row : Double(sizes[now].map(\.height) ?? CGFloat(Self.row))) + DS.Words.below)
                .transition(isStill ? .opacity : .asymmetric(
                    insertion: .offset(y: DS.Words.rise).combined(with: .opacity).animation(DS.Words.arrive), removal: .offset(y: -DS.Words.away).combined(with: .opacity).animation(DS.Words.leaveUp)))
            }
        }
    }
}

/// Soft black behind the three lines. It fades out on all four sides, so that no end of it shows over a bright picture.
private struct WordsField: View {
    var body: some View {
        GeometryReader { space in
            let (x, y) = (min(DS.Words.fieldFade / max(space.size.width, 1), 0.5), min(DS.Words.fieldFade / max(space.size.height, 1), 0.5))
            Rectangle().fill(.black.opacity(0.3)).mask(Self.fade(x, .leading, .trailing)).mask(Self.fade(y, .top, .bottom))
        }.allowsHitTesting(false)
    }
    private static func fade(_ part: Double, _ from: UnitPoint, _ to: UnitPoint) -> LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: part), .init(color: .black, location: 1 - part), .init(color: .clear, location: 1)], startPoint: from, endPoint: to)
    }
}

/// One of the three. It is set at the size of the line that is sung and only drawn smaller, so it grows without breaking anew.
private struct StageLine: View {
    let row: WordRows.Row, text: String, role: Int, width: Double, isHovered: Bool, isPressed: Bool
    let sized: (CGSize) -> Void, hover: (Bool) -> Void, press: (Bool) -> Void, jump: () -> Void
    @State private var size = CGSize.zero
    /// A very long line is set smaller, so that it has two rows. The size is chosen here and not by the text: the white line and
    /// the lit one over it would each choose their own, and the letters would look doubled.
    private var letterSize: Double {
        [1, 0.9, 0.8].map { $0 * DS.Words.stage }.first { size in
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let box = NSAttributedString(string: text, attributes: [.font: font]).boundingRect(with: CGSize(width: width, height: .infinity), options: .usesLineFragmentOrigin)
            return box.height < (font.ascender - font.descender + font.leading) * 2.5
        } ?? 0.7 * DS.Words.stage
    }
    private func letters(_ size: Double) -> some View { Text(text).font(DS.Words.font(size)).lineHeight(.exact(points: DS.Words.stageHeight * size / DS.Words.stage)) }
    var body: some View {
        let isNow = role == 0, scale = isNow ? 1 : DS.Words.stageQuiet, letters = letters(letterSize)
        let ink = isNow || isHovered ? 0.82 : role < 0 ? DS.Words.before : DS.Words.after
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        Button(action: jump) {
            Widened(width: width) { letters.foregroundStyle(.white).opacity(ink).overlay(alignment: .topLeading) { if isNow { LitWords(row: row, text: letters).transition(.opacity) } } }
                .lineLimit(2).multilineTextAlignment(.leading)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0; sized($0) }
                .scaleEffect(scale, anchor: .topLeading)
            .shadow(color: .black.opacity(0.6), radius: 14)
            .frame(width: drawn.width, height: drawn.height, alignment: .topLeading)
            .background(alignment: .leading) {
                if isHovered, !isNow {
                    Chip(time: row.start, isPressed: isPressed, hasRing: false).frame(width: drawn.width + DS.Words.chipSides * 2 + DS.Words.chipTime, height: drawn.height + DS.Words.chipEnds * 2)
                        .offset(x: -DS.Words.chipSides).transition(.opacity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(Silent(pressed: press)).pointerStyle(.link).onHover(perform: hover).allowsHitTesting(!isNow)
        .animation(DS.Motion.hover, value: isHovered)
        .accessibilityLabel(text).accessibilityHint("Plays from here")
    }
}

/// Only the line that is sung, for the library's side panel.
struct LyricLine: View {
    let font: Font
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var line: Int?
    var body: some View {
        let lines = app.now.lyrics?.lines ?? []
        // Not a Group: with nothing in it, its task would never start.
        ZStack(alignment: .leading) {
            if let line, lines.indices.contains(line), !lines[line].text.isEmpty {
                Text(lines[line].text).font(font).foregroundStyle(DS.Ink.primary).lineLimit(2).id(line).transition(.line(isStill: isStill))
            }
        }
        .animation(DS.Motion.swap, value: line)
        .modifier(FollowsSong(line: $line))
    }
}
