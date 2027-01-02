import AppKit
import LivingColor
import Shared
import SwiftUI

/// What a row has to know about itself.
struct RowState: Equatable {
    /// Its place among the songs, which follows along while others are dragged. Nil above the list, as in the history.
    var number: Int?
    var isSelected = false
    /// While songs are dragged, no row answers the pointer.
    var isQuiet = false
    /// The keyboard is on it.
    var isRinged = false
    /// Songs would land right below it.
    var isAboveGap = false
}

/// Between which rows something lands.
struct Landing<Row> { let above: [Row]; let next: Row? }

/// A list of songs that are put in order by hand, drawn by SingBing alone. A dragged song leaves the list and
/// follows the pointer, the others move apart, and it lands in the gap. The rules are in docs/DESIGN.md.
struct SongList<Row: Identifiable, Content: View>: View where Row.ID: Hashable & Sendable {
    let rows: [Row]
    /// Rows at the top that are not part of the order, such as the history.
    var fixed = 0
    let height: (Row) -> Double
    let isSong: (Row) -> Bool
    /// Songs can be dropped into the list, but not put elsewhere in it, where it is sorted by something.
    var isMovable = true
    /// Names for VoiceOver.
    let name: (Row) -> String
    let play: (Row.ID) -> Void
    let remove: ((Set<Row.ID>) -> Void)?
    let move: (Set<Row.ID>, Landing<Row>) -> Void
    let drop: ([Track], Landing<Row>) -> Void
    /// What lifted rows bring to another place, such as a playlist in the side menu. Nil if they can't go elsewhere.
    var tracks: ((Set<Row.ID>) -> [Track])?
    /// Everything that Command+A means, if the list shows only a part of it.
    var all: (() -> Set<Row.ID>)?
    @Binding var selected: Set<Row.ID>
    @ViewBuilder let content: (Row, RowState) -> Content

    @State private var hand = Hand<Row.ID>()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var size = CGSize(width: 0, height: 1400)
    /// The part that is on the screen, in steps, so that scrolling doesn't build the list anew all the time.
    @State private var step = 0
    @State private var anchor: Row.ID?
    @State private var cursor: Row.ID?
    /// Where songs were just removed, for the next arrow key.
    @State private var vacated: Int?
    /// The arrow keys were used last, and not the mouse.
    @State private var isByKeys = false
    @State private var id = UUID()
    @FocusState private var isFocused: Bool
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill

    private static var stepHeight: Double { 200 }
    private var space: NamedCoordinateSpace { .named("songs") }

    var body: some View {
        let layout = layout, places = layout.places()
        let seen = Double(step - 2) * Self.stepHeight ... Double(step + 3) * Self.stepHeight + size.height
        ScrollView {
            ZStack(alignment: .topLeading) {
                if let top = places.gapTop, let gap = layout.gap { Gap(count: layout.coming).frame(height: layout.gapHeight).offset(y: top).id(gap).transition(.opacity) }
                ForEach(rows.filter { hand.lifted.contains($0.id) || places.tops[$0.id].map { seen.contains($0) } ?? false }) { row in
                    let isLifted = hand.lifted.contains(row.id)
                    content(row, RowState(number: places.numbers[row.id], isSelected: selected.contains(row.id), isQuiet: hand.isBusy, isRinged: isByKeys && isFocused && Keyboard.shared.isUsed && cursor == row.id, isAboveGap: places.gapTop != nil && places.gapTop == places.tops[row.id].map { $0 + height(row) }))
                        .frame(maxWidth: .infinity).frame(height: height(row))
                        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { if !RowKeys.has($0.location) { tap(row) } })
                        .modifier(MoveActions(isOn: isSong(row) && isMovable && !layout.isFixed(row.id)) { nudge([row.id], by: $0) })
                        .opacity(!isLifted ? 1 : hand.isCopy ? 0.4 : 0).accessibilityHidden(isLifted && !hand.isCopy)
                        .offset(y: places.tops[row.id] ?? places.gapTop ?? 0)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: max(places.height, size.height), alignment: .topLeading)
            .contentShape(Rectangle())
            .simultaneousGesture(drag, including: isMovable ? .all : .subviews)
            .simultaneousGesture(hold, including: isMovable ? .all : .subviews)
            .animation(isStill ? DS.Motion.still : DS.Motion.part, value: rows.map(\.id))
        }
        .scrollIndicators(.never)
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in
            hand.scrolled = new
            let now = Int(max(new, 0) / Self.stepHeight)
            if now != step { step = now }
            if hand.isFollowing || hand.coming > 0 { follow() }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .preference(key: LiftedSongs.self, value: lifted(places))
        .coordinateSpace(space)
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { hand.origin = $0 }
        .takesSongs(over: { aim($0) }, leave: { close() }, landing: { landingPoint }, id: id) { songs in
            drop(songs, landing(hand.gap ?? rows.count))
            close()
        }
        // Behind the rows and not around them: everything inside a view with the keyboard counts as focused.
        .background {
            Color.clear.focusable().focused($isFocused).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat], action: arrow)
                .onKeyPress(.return) { guard let id = cursor, selected.contains(id) else { return .ignored }; play(id); return .handled }
                .onKeyPress(.escape) { if selected.isEmpty { return .ignored }; selected = []; return .handled }
                .onDeleteCommand {
                    guard !selected.isEmpty, let remove else { return }
                    vacated = songs.firstIndex { selected.contains($0.id) }
                    remove(selected)
                }
                .onCommand(#selector(NSResponder.selectAll(_:))) { selected = all?() ?? Set(songs.map(\.id)) }
        }
        .onChange(of: isFocused) { _, isOn in ListFocus.shared.isOn = isOn }
        .onChange(of: ListFocus.shared.taken) { isFocused = false }
        .onDisappear { if isFocused { ListFocus.shared.isOn = false }; if hand.isFollowing { Carry.shared.began = nil; Carry.shared.letGo() }; hand.letGo() }
        .onChange(of: rows.map(\.id)) { _, now in
            selected.formIntersection(all?() ?? Set(now))
            // The order has changed: what was lifted is a row again, in the same place on the screen.
            if hand.isLanding { finish() }
        }
    }

    private var layout: RowLayout<Row.ID> {
        RowLayout(rows: rows.map { .init(id: $0.id, height: height($0), isSong: isSong($0)) }, fixed: min(fixed, rows.count), lifted: hand.isCopy ? [] : Set(hand.lifted),
                  gap: hand.isCopy ? nil : hand.gap, gapHeight: songHeight, coming: hand.coming > 0 ? hand.coming : hand.lifted.count)
    }
    private var songs: [Row] { rows.dropFirst(fixed).filter(isSong) }
    private var songHeight: Double { songs.first.map(height) ?? DS.Size.songRow }
    private func landing(_ gap: Int) -> Landing<Row> {
        let staying = rows.filter { !hand.lifted.contains($0.id) }
        return Landing(above: Array(staying.prefix(gap)), next: staying.dropFirst(gap).first)
    }

    // MARK: The lifted row

    private func lifted(_ places: RowLayout<Row.ID>.Places) -> AnyView? {
        guard let id = hand.grabbed, let row = rows.first(where: { $0.id == id }) else { return nil }
        return AnyView(Lifted(hand: hand, count: hand.lifted.count, width: size.width, track: hand.isOut ? tracks?([id]).first : nil) {
            content(row, RowState(number: places.gapNumber, isQuiet: true)).frame(width: size.width, height: height(row))
        })
    }

    // MARK: Dragging

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: space, inputKinds: [.pointer, .indirectTouch, .pencil])
            .onChanged { pull(from: $0.startLocation, to: $0.location) }.onEnded { _ in release() }
    }
    /// A finger scrolls. It lifts a song once it has rested on it.
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: DS.Motion.holdLift, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: space, inputKinds: .directTouch))
            .onChanged { if case .second(true, let drag?) = $0 { hand.isTouch = true; pull(from: drag.startLocation, to: drag.location) } }.onEnded { _ in release(); hand.isTouch = false }
    }

    private func pull(from start: CGPoint, to now: CGPoint) {
        if hand.isIgnored { return }
        if !hand.isFollowing {
            guard !hand.isBusy, pickUp(at: start) else { hand.isIgnored = true; return }
        }
        hand.pointer = now
        // Within its list a row moves only up and down, and its edges stay on the edges of the others.
        hand.place = CGPoint(x: isInside(now) ? 0 : now.x - hand.grip.width, y: now.y - hand.grip.height)
        follow()
    }

    private func pickUp(at start: CGPoint) -> Bool {
        let layout = layout, places = layout.places(), y = start.y + hand.scrolled
        guard let row = rows.dropFirst(fixed).first(where: { row in isSong(row) && places.tops[row.id].map { $0 <= y && y < $0 + height(row) } ?? false }),
              let top = places.tops[row.id] else { return false }
        let ids = selected.contains(row.id) ? songs.map(\.id).filter(selected.contains) : [row.id]
        hand.grip = CGSize(width: start.x, height: start.y - (top - hand.scrolled))
        hand.place = CGPoint(x: 0, y: top - hand.scrolled)
        var without = layout
        without.lifted = Set(ids)
        let home = without.home(of: row.id)
        hand.home = home
        withAnimation(animation(DS.Motion.part)) { hand.lifted = ids; hand.grabbed = row.id; hand.gap = home }
        hand.isFollowing = true
        hand.feel.begin(.gaps, at: Double(home) + 0.5)
        isByKeys = false
        if tracks != nil { Carry.shared.began = CGPoint(x: start.x + hand.origin.x, y: start.y + hand.origin.y) }
        withAnimation(animation(DS.Motion.lift)) { hand.isUp = true }
        hand.watch(cancel: { cancel() }, tick: { scrollAlong() })
        return true
    }

    private func isInside(_ point: CGPoint) -> Bool { CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40).contains(point) }

    /// Opens the gap where the lifted row is now. Outside the list it is back where the song came from.
    private func follow() {
        if hand.coming > 0 { return open(isMovable ? layout.gap(near: hand.pointer.y + hand.scrolled) : rows.count) }
        let isInside = isInside(hand.pointer)
        let point = CGPoint(x: hand.pointer.x + hand.origin.x, y: hand.pointer.y + hand.origin.y)
        if tracks != nil { Carry.shared.rest(at: point) }
        // Over the queue or a playlist elsewhere, that is where they would go.
        if tracks != nil, !isInside { hand.isAway = Carry.shared.aim(point, count: hand.lifted.count, from: id) }
        else if hand.isAway || Carry.shared.isOver { hand.isAway = false; Carry.shared.letGo() }
        // A wide row would hide the narrow list it is taken to.
        if hand.isOut == isInside { withAnimation(animation(DS.Motion.lift)) { hand.isOut = !isInside } }
        // In the gap around the page they are taken out, and with a finger also well to the left of the list.
        let isLeaving = remove != nil && !isInside && !hand.isAway && (Carry.shared.isInGap(point) || (hand.isTouch && hand.pointer.x < -120))
        if isLeaving != hand.isLeaving { withAnimation(DS.Motion.hover) { hand.isLeaving = isLeaving } }
        // Outside, nothing moves within the list: the songs stay in their places, dimmed, and the others don't make room.
        let isCopy = !isInside && !isLeaving
        if isCopy != hand.isCopy { withAnimation(animation(DS.Motion.part)) { hand.isCopy = isCopy } }
        open(isLeaving ? nil : isInside ? layout.gap(near: hand.place.y + songHeight / 2 + hand.scrolled) : hand.home)
    }
    private func open(_ gap: Int?) {
        guard gap != hand.gap else { return }
        if let gap { hand.feel.move(to: Double(gap) + 0.5, "songs") }
        withAnimation(animation(DS.Motion.part)) { hand.gap = gap }
    }

    /// Near an edge the list moves along, the faster the nearer.
    private func scrollAlong() {
        let edge = 56.0, y = hand.pointer.y
        let near = y < edge ? -(edge - max(y, 0)) / edge : y > size.height - edge ? (min(y, size.height) - size.height + edge) / edge : 0
        guard near != 0 else { return }
        let most = max(layout.places().height - size.height, 0)
        let new = min(max(hand.scrolled + near * abs(near) * 900 / 60, 0), most)
        if abs(new - hand.scrolled) > 0.1 { scroll.scrollTo(y: new) }
    }

    private func release() {
        hand.isIgnored = false
        Carry.shared.stopResting()
        guard hand.isFollowing else { return }
        // Outside of every list they only go back, and that is no drop.
        if !hand.isCopy || hand.isAway { Carry.shared.dropped() }
        if hand.isLeaving, let remove { return takeOut(remove) }
        if hand.isAway, let tracks {
            let songs = tracks(Set(hand.lifted))
            hand.isAway = false
            return takeOut { _ in Carry.shared.drop(songs) }
        }
        Carry.shared.letGo()
        land(hand.gap ?? hand.home)
    }
    private func cancel() {
        guard hand.isFollowing else { return }
        hand.isIgnored = true
        (hand.isAway, hand.isLeaving) = (false, false)
        Carry.shared.stopResting()
        Carry.shared.letGo()
        open(hand.home)
        land(hand.home)
    }

    /// The row flies into the gap. Then the order changes, which nobody sees, because everything is in its place already.
    private func land(_ gap: Int) {
        hand.stopWatching()
        hand.isFollowing = false
        Carry.shared.began = nil
        if hand.isCopy { withAnimation(animation(DS.Motion.part)) { hand.isCopy = false; hand.gap = gap } }
        let ids = Set(hand.lifted), landing = landing(gap), isSame = gap == hand.home && ids.count == 1
        let top = (layout.places().gapTop ?? 0) - hand.scrolled
        withAnimation(animation(DS.Motion.land), completionCriteria: .logicallyComplete) {
            hand.place = CGPoint(x: 0, y: top)
            hand.isOut = false
            hand.isUp = false
        } completion: {
            guard !hand.lifted.isEmpty, !hand.isFollowing else { return }
            if isSame || hand.isIgnored { return finish() }
            hand.isLanding = true
            move(ids, landing)
            // A playlist is written first. If nothing changes, the row goes back.
            Task { try? await Task.sleep(for: .seconds(1)); if hand.isLanding { finish() } }
        }
    }
    private func takeOut(_ remove: @escaping (Set<Row.ID>) -> Void) {
        hand.stopWatching()
        hand.isFollowing = false
        Carry.shared.began = nil
        let ids = Set(hand.lifted)
        withAnimation(DS.Motion.swap, completionCriteria: .logicallyComplete) { hand.isGone = true } completion: {
            remove(ids)
            Carry.shared.letGo()
            hand.letGo()
        }
    }
    private func finish() {
        hand.isLanding = false
        // One song lies in its place already. Of several, the others unfold below the first.
        withAnimation(hand.lifted.count > 1 ? animation(DS.Motion.part) : nil) { hand.lifted = []; hand.grabbed = nil; hand.gap = nil }
    }

    private func animation(_ full: Animation) -> Animation { isStill ? DS.Motion.still : full }

    // MARK: Songs from elsewhere

    private func aim(_ point: CGPoint) {
        guard hand.lifted.isEmpty else { return }
        hand.pointer = CGPoint(x: point.x - hand.origin.x, y: point.y - hand.origin.y)
        if hand.coming == 0 {
            hand.watch(cancel: nil, tick: { scrollAlong() })
            let gap = isMovable ? layout.gap(near: hand.pointer.y + hand.scrolled) : rows.count
            hand.feel.begin(.gaps, at: Double(gap) + 0.5)
            withAnimation(animation(DS.Motion.part)) { hand.coming = max(Carry.shared.count, 1); hand.gap = gap }
        } else { follow() }
    }
    private func close() {
        guard hand.coming > 0 else { return }
        hand.stopWatching()
        withAnimation(animation(DS.Motion.part)) { hand.gap = nil; hand.coming = 0 }
    }
    /// The middle of the gap, where what is carried comes down.
    private var landingPoint: CGPoint? {
        layout.places().gapTop.map { CGPoint(x: hand.origin.x + 40, y: hand.origin.y + min(max($0 - hand.scrolled, 0), size.height) + songHeight / 2) }
    }

    // MARK: Selecting

    private func tap(_ row: Row) {
        guard isSong(row), !rows.prefix(fixed).contains(where: { $0.id == row.id }) else { return }
        isFocused = true
        isByKeys = false
        let keys = HeldKeys.now
        if keys.contains(.shift) { select(from: anchor ?? row.id, to: row.id) } else if keys.contains(.command) {
            if selected.remove(row.id) == nil { selected.insert(row.id) }
            (anchor, cursor) = (row.id, row.id)
        } else { selected = []; (anchor, cursor) = (row.id, row.id) }
    }
    private func select(from first: Row.ID, to last: Row.ID) {
        let ids = songs.map(\.id)
        guard let a = ids.firstIndex(of: first), let b = ids.firstIndex(of: last) else { return }
        selected = Set(ids[min(a, b)...max(a, b)])
        (anchor, cursor) = (first, last)
    }

    private func arrow(_ press: SwiftUI.KeyPress) -> SwiftUI.KeyPress.Result {
        let way = press.key == .upArrow ? -1 : 1, keys = press.modifiers.intersection([.command, .control, .option, .shift])
        if keys == .option, isMovable, !selected.isEmpty { nudge(selected, by: way); return .handled }
        if keys == [.option, .shift], isMovable, !selected.isEmpty, way < 0 { nudge(selected, by: -rows.count); return .handled }
        guard keys.subtracting(.shift).isEmpty, !songs.isEmpty else { return .ignored }
        let ids = songs.map(\.id), at = cursor.flatMap { selected.isEmpty ? nil : ids.firstIndex(of: $0) }
        // After Delete the next song is the one that moved up into the place.
        let left = vacated.map { min($0, ids.count - 1) }
        let next = ids[at.map { min(max($0 + way, 0), ids.count - 1) } ?? cursor.flatMap(ids.firstIndex) ?? left ?? (way > 0 ? 0 : ids.count - 1)]
        vacated = nil
        isByKeys = true
        Keyboard.shared.isUsed = true
        select(from: keys == .shift ? anchor ?? next : next, to: next)
        show(next)
        return .handled
    }
    /// Moves songs up or down without the mouse.
    private func nudge(_ ids: Set<Row.ID>, by way: Int) {
        guard !hand.isBusy, let first = songs.first(where: { ids.contains($0.id) }) else { return }
        var without = layout
        without.lifted = ids
        let old = without.home(of: first.id), new = min(max(old + way, fixed), rows.count - ids.count)
        guard new != old || ids.count > 1 else { return }
        let staying = rows.filter { !ids.contains($0.id) }
        move(ids, Landing(above: Array(staying.prefix(new)), next: staying.dropFirst(new).first))
        let place = staying.prefix(new).dropFirst(fixed).count(where: isSong) + 1
        AccessibilityNotification.Announcement("\(name(first)) moved to position \(place) of \(songs.count)").post()
    }
    private func show(_ id: Row.ID) {
        guard let top = layout.places().tops[id] else { return }
        if top < hand.scrolled { scroll.scrollTo(y: top) } else if top + songHeight > hand.scrolled + size.height { scroll.scrollTo(y: top + songHeight - size.height) }
    }
}

/// The keys that were held when the event that is being answered happened, and not the ones that are held now.
@MainActor enum HeldKeys {
    /// Tests send events past the app's own line of them.
    static var forTests: NSEvent.ModifierFlags?
    static var now: NSEvent.ModifierFlags { (forTests ?? NSApp.currentEvent?.modifierFlags ?? []).intersection([.command, .shift, .control]) }
}

/// Whether the keyboard is in a list that answers the arrow keys itself.
@MainActor @Observable final class ListFocus {
    static let shared = ListFocus()
    @ObservationIgnored var isOn = false
    /// Counts how often something else was clicked that the arrow keys belong to from then on.
    private(set) var taken = 0
    func take() {
        guard isOn else { return }
        isOn = false
        taken += 1
    }
}

private extension RowLayout { func isFixed(_ id: ID) -> Bool { rows.prefix(fixed).contains { $0.id == id } } }

/// What is in the hand: the lifted songs, where they are, and the gap that is open for them.
@MainActor @Observable private final class Hand<ID: Hashable & Sendable> {
    /// In the order of the list.
    var lifted: [ID] = []
    /// The one that is seen.
    var grabbed: ID?
    var gap: Int?
    /// How many songs are on their way from elsewhere.
    var coming = 0
    /// The upper left corner of the lifted row, in the list's frame. Only the lifted row reads it, so the list stands still while the pointer moves.
    var place = CGPoint.zero
    var isUp = false
    /// Outside its list a row is small, and nearer to the pointer.
    var isOut = false
    /// The songs stay in the list too, because they would land somewhere else.
    var isCopy = false
    /// Let go here, it is taken out of the list.
    var isLeaving = false
    var isGone = false
    @ObservationIgnored var isTouch = false
    @ObservationIgnored var isFollowing = false
    @ObservationIgnored let feel = Feel()
    /// The song is down, and the new order is on its way.
    @ObservationIgnored var isLanding = false
    /// This drag began beside a song, or was given up.
    @ObservationIgnored var isIgnored = false
    /// The songs are over another place that takes them.
    @ObservationIgnored var isAway = false
    /// The list's corner in the window.
    @ObservationIgnored var origin = CGPoint.zero
    @ObservationIgnored var home = 0
    @ObservationIgnored var grip = CGSize.zero
    @ObservationIgnored var pointer = CGPoint.zero
    @ObservationIgnored var scrolled = 0.0
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var ticks: Task<Void, Never>?

    var isBusy: Bool { !lifted.isEmpty || coming > 0 }

    func watch(cancel: (@MainActor () -> Void)?, tick: @escaping @MainActor () -> Void) {
        stopWatching()
        if let cancel { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated(cancel)
            return nil
        } }
        ticks = Task { while (try? await Task.sleep(for: .milliseconds(16))) != nil { tick() } }
    }
    func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        ticks?.cancel()
    }
    func letGo() {
        stopWatching()
        (lifted, grabbed, gap, coming, isUp, isFollowing, isLanding) = ([], nil, nil, 0, false, false, false)
        (isOut, isCopy, isLeaving, isGone) = (false, false, false, false)
    }
}

private struct Gap: View {
    let count: Int
    var body: some View {
        RoundedRectangle(DS.Radius.row).strokeBorder(DS.Ink.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            .overlay { if count > 1 { Text("\(count) songs").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) } }
            .padding(.vertical, 1).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The lifted song goes up to the window, which draws it above everything. In the list it would be cut off at the edge.
private struct LiftedSongs: PreferenceKey {
    static var defaultValue: AnyView? { nil }
    static func reduce(value: inout AnyView?, nextValue: () -> AnyView?) { value = value ?? nextValue() }
}
extension View {
    /// Where the songs of the lists inside are drawn while they are dragged.
    func showsLifted() -> some View { overlayPreferenceValue(LiftedSongs.self, alignment: .topLeading) { $0 } }
}

private struct Lifted<ID: Hashable & Sendable, Content: View>: View {
    let hand: Hand<ID>
    let count: Int
    /// The row's own width.
    let width: Double
    /// Given while it is outside its list.
    let track: Track?
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let carry = Carry.shared
        if let track {
            CarriedSong(cover: track.cover, coverName: track.coverName, title: track.title, detail: track.artist, count: count, isUp: hand.isUp)
                .modifier(Leaving(isLeaving: hand.isLeaving)).opacity(hand.isGone ? 0 : 1)
                .modifier(Carried(at: CGPoint(x: hand.origin.x + hand.place.x + hand.grip.width, y: hand.origin.y + hand.place.y + hand.grip.height)))
                .transition(.opacity)
        } else {
            // Whole at the edge of the page.
            let x = hand.origin.x + hand.place.x, most = carry.page.maxX - width - 8, least = carry.page.minX + 8
            content
                .padding(.vertical, DS.Size.rowGap / 2)
                .modifier(Leaving(isLeaving: hand.isLeaving))
                .liftedLook(isUp: hand.isUp, count: count, isStill: isStill || width > 600)
                // A wide row would hang over the page, so it only gets brighter.
                .nudged(by: carry.drops, grows: width <= 600)
                .opacity(hand.isGone ? 0 : 1)
                .offset(x: carry.page.isEmpty || least > most ? x : min(max(x, least), most), y: hand.origin.y + hand.place.y)
                .allowsHitTesting(false).accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}
private struct Leaving: ViewModifier {
    let isLeaving: Bool
    func body(content: Content) -> some View {
        content.opacity(isLeaving ? 0.5 : 1)
            .overlay {
                if isLeaving { Text("Remove").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).padding(.horizontal, 14).frame(height: 32).background(DS.Ink.lifted, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.edge)).transition(.opacity) }
            }
    }
}

extension View {
    /// What is in the hand: opaque, a little larger, with a shadow, and with the edges of the others below it.
    func liftedLook(isUp: Bool, count: Int, isStill: Bool) -> some View {
        background {
            ZStack {
                if count > 1 { ForEach((1...min(count - 1, 2)).reversed(), id: \.self) { LiftedSurface().padding(.horizontal, Double($0) * 8).offset(y: isUp ? Double($0) * 6 : 0) } }
                LiftedSurface()
            }
            .compositingGroup().shadow(color: .black.opacity(isUp ? 0.55 : 0), radius: 14, y: 12).opacity(isUp ? 1 : 0)
        }
        .overlay(alignment: .topTrailing) { if count > 1 { CountPill(count: count).offset(x: 6, y: -10).opacity(isUp ? 1 : 0) } }
        // It grows from near its left end, so that its number stays below the others'.
        .scaleEffect(isUp && !isStill ? 1.02 : 1, anchor: UnitPoint(x: 0.06, y: 0.5))
    }
}

/// Opaque, so that no text shows through, and in the color that the page has in that place. A gray one looked like a piece of another app.
struct LiftedSurface: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    var body: some View {
        // Behind a visualizer the page is black and the cards are dark, so there is only a breath of the color.
        let part = app.settings.choices.visualizer == nil ? 0.62 : 0.18, shape = RoundedRectangle(DS.Radius.row)
        GeometryReader { space in
            // In steps, so that it isn't drawn anew for every point that it moves.
            let frame = space.frame(in: .named("window")), left = (frame.minX / 16).rounded() * 16, width = max(frame.width, 1)
            shape.fill(DS.Ink.solid)
                .overlay(shape.fill(LinearGradient(colors: [scheme.field1Color, scheme.field2Color], startPoint: UnitPoint(x: -left / width, y: 0.5), endPoint: UnitPoint(x: (app.windowSize.width - left) / width, y: 0.5))).opacity(part))
                .overlay(shape.fill(DS.Ink.fill))
                .overlay(shape.strokeBorder(DS.Ink.edge, lineWidth: 1))
        }
    }
}

struct CountPill: View {
    let count: Int
    @Environment(\.scheme) private var scheme
    var body: some View {
        Text(count.formatted()).font(DS.Font.label).foregroundStyle(.black).padding(.horizontal, 9).frame(minWidth: 26, minHeight: 24).background(scheme.accentColor, in: Capsule(style: .circular))
    }
}

private struct MoveActions: ViewModifier {
    let isOn: Bool
    let move: (Int) -> Void
    func body(content: Content) -> some View {
        content.accessibilityActions { if isOn { Button("Move Up") { move(-1) }; Button("Move Down") { move(1) } } }
    }
}

// MARK: How a song row answers

/// Where the small keys in the rows are, in the window. A row hears every click in it, also those on its keys, and leaves these alone.
@MainActor enum RowKeys {
    static var places: [UUID: CGRect] = [:]
    static func has(_ point: CGPoint) -> Bool { places.values.contains { $0.contains(point) } }
}

/// The one shape behind a song: lit by the pointer, a press, the selection or because it is playing.
struct RowLook: ViewModifier {
    let isSelected: Bool
    var isNow = false
    var isQuiet = false
    var isRinged = false
    @Binding var isHovered: Bool
    /// A click. With Command or Shift it only selects, which the list does itself unless `select` is given.
    let play: () -> Void
    var select: ((NSEvent.ModifierFlags) -> Void)?
    @GestureState private var isHeld = false
    @State private var isDown = false
    @State private var clicks = 0
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.appearsActive) private var isFront
    @Environment(\.scheme) private var scheme
    @Environment(\.card) private var card

    func body(content: Content) -> some View {
        let isPressed = (isHeld || isDown) && !isQuiet
        // On some songs' colors the title of the playing row can only be read if the row is darker.
        let row = isNow && !isSelected ? scheme.playingRow(on: card) : .light
        let light = DS.Light.of(isHovered: isHovered && !isQuiet, isPressed: isPressed, isSelected: isSelected, isNow: isNow, isBehind: !isFront)
        content
            .background {
                let shape = RoundedRectangle(DS.Radius.row)
                shape.fill(.white).opacity(light - (Scheme.RowFill.light.white - row.white)).animation(isHovered ? DS.Motion.hover : DS.Motion.hoverOut, value: light)
                    .background { if row.black > 0 { shape.fill(.black.opacity(row.black)) } }
            }
            .overlay { if isRinged { RoundedRectangle(DS.Radius.row).strokeBorder(.white, lineWidth: 2).allowsHitTesting(false) } }
            .scaleEffect(isPressed && !isStill ? DS.Depth.row : 1).animation(isPressed ? DS.Motion.press : DS.Motion.release, value: isPressed)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global, inputKinds: [.pointer, .indirectTouch]).updating($isHeld) { value, isHeld, _ in
                isHeld = !RowKeys.has(value.startLocation) && abs(value.translation.width) + abs(value.translation.height) < 4
            })
            // Not a button: a button would keep the mouse to itself, and then the row couldn't be dragged.
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                guard !RowKeys.has(tap.location) else { return }
                let keys = HeldKeys.now
                select?(keys)
                guard keys.isEmpty else { return }
                isDown = true
                clicks += 1
                play()
            })
            .task(id: clicks) {
                guard isDown else { return }
                try? await Task.sleep(for: DS.Motion.shortestPress)
                isDown = false
            }
    }
}

/// Three bars beside the playing song. They move while it plays, and stand still when it is paused.
struct NowBars: View {
    /// On a cover they are white, so that they show on every picture.
    var isOnCover = false
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    var body: some View {
        Bars(color: isOnCover ? .white : NSColor(scheme.accentColor).cgColor, isPlaying: app.player.isPlaying, isStill: reducesMotion)
            .frame(width: 13, height: 12).accessibilityHidden(true)
    }

    /// The system moves them by itself, at a low rate, and not at all where nobody can see them.
    private struct Bars: NSViewRepresentable {
        let color: CGColor, isPlaying: Bool, isStill: Bool
        func makeNSView(context: Context) -> BarsView { BarsView() }
        func updateNSView(_ view: BarsView, context: Context) { view.show(color, isPlaying, isStill) }
    }
    final class BarsView: NSView {
        private let bars = (0..<3).map { _ in CALayer() }
        /// Paused they still are three bars of different heights. Lying flat they looked like three dots.
        private static let rest = [6.0, 10, 7]
        private var state: (Bool, Bool)?
        override var isFlipped: Bool { false }
        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for (at, bar) in bars.enumerated() {
                (bar.anchorPoint, bar.position, bar.cornerRadius) = (.zero, CGPoint(x: Double(at) * 5, y: 0), 1.5)
                bar.bounds = CGRect(x: 0, y: 0, width: 3, height: Self.rest[at])
                layer?.addSublayer(bar)
            }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil, let state { move(state.0, state.1) } }
        func show(_ color: CGColor, _ isPlaying: Bool, _ isStill: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars { bar.backgroundColor = color }
            CATransaction.commit()
            guard state?.0 != isPlaying || state?.1 != isStill else { return }
            state = (isPlaying, isStill)
            move(isPlaying, isStill)
        }
        private func move(_ isPlaying: Bool, _ isStill: Bool) {
            for (at, bar) in bars.enumerated() {
                // They settle together and start one after another.
                let old = bar.presentation()?.bounds.height ?? bar.bounds.height, new = isPlaying ? [7.0, 12, 9][at] : Self.rest[at], wait = isPlaying ? Double(at) * 0.12 : 0
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bar.bounds.size.height = new
                CATransaction.commit()
                bar.removeAnimation(forKey: "beat")
                guard !isStill else { continue }
                if window != nil, old != new {
                    let move = CABasicAnimation(keyPath: "bounds.size.height")
                    (move.fromValue, move.toValue, move.duration, move.fillMode) = (old, new, isPlaying ? 0.3 : 0.25, .backwards)
                    move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    move.beginTime = bar.convertTime(CACurrentMediaTime(), from: nil) + wait
                    bar.add(move, forKey: "stand")
                }
                guard isPlaying else { continue }
                let beat = CAKeyframeAnimation(keyPath: "bounds.size.height")
                beat.values = [[7.0, 4, 11, 6, 9, 7], [12.0, 7, 9, 6.5, 11, 12], [9.0, 12, 4, 8, 5, 9]][at]
                beat.duration = [1.9, 1.6, 2.1][at]
                beat.calculationMode = .cubic
                beat.repeatCount = .infinity
                beat.beginTime = bar.convertTime(CACurrentMediaTime(), from: nil) + wait + 0.3
                beat.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
                bar.add(beat, forKey: "beat")
            }
        }
    }
}
