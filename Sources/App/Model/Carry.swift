import AppKit
import Observation
import Shared
import SwiftUI

/// Songs on their way from a list or a cover to the queue or a playlist. SingBing draws and moves them itself,
/// because the Mac's own dragging brings a picture, a badge and a highlight that don't belong here.
@MainActor @Observable final class Carry {
    static let shared = Carry()
    /// How wide a song is that is carried through the window.
    static let width = 300.0

    struct Item {
        let title: String, detail: String
        let cover: CoverID?
        let coverName: String
        var count = 1
        let load: @MainActor () async -> [Track]
    }
    /// A place that can take songs. Points are in the window's frame.
    struct Spot {
        var frame = CGRect.zero
        var accepts = true
        /// A list in which the songs get a row.
        var isList = false
        var over: (CGPoint) -> Void = { _ in }
        var leave: () -> Void = {}
        /// Where the songs fly to. Nil if they fade where they are.
        var landing: () -> CGPoint? = { nil }
        /// The songs, and a word for when they are there.
        var drop: ([Track]) -> Void = { _ in }
        fileprivate(set) weak var owner: Owner?
    }

    private(set) var item: Item?
    /// The pointer. Only the carried row reads it.
    private(set) var place = CGPoint.zero
    private(set) var isUp = false
    /// The narrow list below the pointer. What is carried is as wide as its rows there.
    private(set) var list: CGRect?
    /// Where the drag that is going on began, in the window. Every place that could take the songs shows itself while it lasts.
    var began: CGPoint?
    /// How many songs are on their way, also if a list shows them itself.
    private(set) var count = 0
    /// Every place that takes songs, as long as its view lives. A view can be drawn once more after it went.
    var spots: [UUID: Spot] { places.filter { $0.value.owner != nil } }
    @ObservationIgnored fileprivate var places: [UUID: Spot] = [:]
    /// Lives as long as the view that takes the songs.
    final class Owner { let id = UUID() }
    /// The page's frame in the window, and how wide the gap around it is. A queue's song is taken out by dropping it there.
    @ObservationIgnored fileprivate(set) var page = CGRect.zero
    @ObservationIgnored fileprivate(set) var gap = 0.0
    /// Opens the queue, if it is hidden.
    @ObservationIgnored fileprivate var openQueue: () -> Void = {}
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// Set while a list moves its own songs, so that they don't land in it twice.
    @ObservationIgnored private var source: UUID?
    @ObservationIgnored private var target: UUID?
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var isIgnored = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var generation = 0

    var isOver: Bool { target != nil }

    func isInGap(_ point: CGPoint) -> Bool { !page.contains(point) && page.insetBy(dx: -gap, dy: -gap).contains(point) }
    /// Songs that rest for a moment at the edge where the queue lives open it.
    func rest(at point: CGPoint) {
        guard page.contains(point), point.x > page.maxX - 28 else { waiting?.cancel(); waiting = nil; return }
        guard waiting == nil else { return }
        waiting = Task {
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            openQueue()
            // The pointer may rest on, and now it is over the queue.
            if (try? await Task.sleep(for: .milliseconds(450))) != nil, item != nil, isUp { aim(place) }
        }
    }
    func stopResting() { waiting?.cancel(); waiting = nil }

    // MARK: From a list or a cover

    func pull(_ item: @autoclosure () -> Item?, from start: CGPoint, to now: CGPoint) {
        if isIgnored { return }
        if self.item == nil || !isUp {
            guard let new = item() else { isIgnored = true; return }
            generation += 1
            (self.item, self.start, began, place, count) = (new, start, start, now, new.count)
            withAnimation(DS.Motion.calm(DS.Motion.lift)) { isUp = true }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                MainActor.assumeIsolated { Carry.shared.cancel() }
                return nil
            }
        }
        place = now
        aim(now)
        rest(at: now)
    }
    func release() {
        defer { isIgnored = false }
        guard isUp, let item else { return }
        guard let id = target, let spot = spots[id], spot.accepts else { return flyBack() }
        dropped()
        stop()
        let now = generation
        withAnimation(isStill ? DS.Motion.still : DS.Motion.land, completionCriteria: .logicallyComplete) { if !isStill, let point = spot.landing() { place = point }; isUp = false } completion: {
            guard self.generation == now else { return }
            Task {
                let songs = await item.load()
                if !songs.isEmpty { spot.drop(songs) }
                self.end()
            }
        }
    }
    /// Nothing flies then. It only fades where it is.
    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private func cancel() {
        isIgnored = true
        flyBack()
    }
    private func flyBack() {
        stop()
        leave()
        let now = generation
        withAnimation(isStill ? DS.Motion.still : DS.Motion.carry, completionCriteria: .logicallyComplete) { if !isStill { place = start }; isUp = false } completion: { if self.generation == now { self.end() } }
    }
    private func stop() {
        began = nil
        stopResting()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
    private func end() {
        leave()
        (item, count, list) = (nil, 0, nil)
    }

    // MARK: From a list that draws its songs itself

    /// - Returns: whether another place takes them here.
    func aim(_ point: CGPoint, count: Int, from source: UUID) -> Bool {
        (self.source, self.count) = (source, count)
        aim(point)
        return target.flatMap { spots[$0]?.accepts } ?? false
    }
    /// Drops a list's own songs at the place they are over.
    func drop(_ songs: [Track]) {
        if let target, let spot = spots[target], spot.accepts { spot.drop(songs) }
        letGo()
    }
    /// How often songs were put down, which nudges what was carried.
    private(set) var drops = 0
    /// Felt and seen in the same moment.
    func dropped() {
        drops += 1
        Clicks.shared.click(.stop, "songs")
    }
    func letGo() {
        leave()
        (source, count) = (nil, 0)
        if list != nil { withAnimation(DS.Motion.calm(DS.Motion.carry)) { list = nil } }
    }

    private func aim(_ point: CGPoint) {
        // The smallest of those that lie above each other: the list and not its card.
        let id = spots.filter { $0.value.frame.contains(point) && $0.key != source }.min { $0.value.frame.width * $0.value.frame.height < $1.value.frame.width * $1.value.frame.height }?.key
        if id != target { leave(); target = id }
        let list = id.flatMap { spots[$0] }.flatMap { $0.isList && $0.accepts && $0.frame.width <= 600 ? $0.frame : nil }
        if list != self.list { withAnimation(DS.Motion.calm(DS.Motion.carry)) { self.list = list } }
        if let id { spots[id]?.over(point) }
    }
    private func leave() {
        if let target { spots[target]?.leave() }
        target = nil
    }
}

extension View {
    /// Can be dragged to the queue or a playlist, with the mouse at once and with a finger after a moment.
    func carries(_ item: @escaping @MainActor () -> Carry.Item?) -> some View { modifier(Carries(item: item)) }
    /// Takes songs that are dropped here.
    func takesSongs(_ isOver: Binding<Bool>, accepts: Bool = true, drop: @escaping ([Track]) -> Void) -> some View {
        takesSongs(accepts: accepts, over: { _ in if !isOver.wrappedValue { withAnimation(DS.Motion.hover) { isOver.wrappedValue = true } } }, leave: { withAnimation(DS.Motion.hoverOut) { isOver.wrappedValue = false } }, drop: drop)
    }
    func takesSongs(accepts: Bool = true, over: @escaping (CGPoint) -> Void, leave: @escaping () -> Void, landing: @escaping () -> CGPoint? = { nil }, id: UUID? = nil, drop: @escaping ([Track]) -> Void) -> some View {
        modifier(TakesSongs(given: id, accepts: accepts, over: over, leave: leave, landing: landing, drop: drop))
    }
}

private struct Carries: ViewModifier {
    let item: @MainActor () -> Carry.Item?
    /// What is carried came from here. It stays in its place, dimmed.
    @State private var isSource = false
    func body(content: Content) -> some View {
        content
            .opacity(isSource && Carry.shared.item != nil ? 0.4 : 1).animation(DS.Motion.hover, value: isSource)
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global, inputKinds: [.pointer, .indirectTouch, .pencil])
                .onChanged { pull($0) }.onEnded { _ in release() })
            .simultaneousGesture(LongPressGesture(minimumDuration: DS.Motion.holdLift, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global, inputKinds: .directTouch))
                .onChanged { if case .second(true, let drag?) = $0 { pull(drag) } }.onEnded { _ in release() })
    }
    private func pull(_ drag: DragGesture.Value) {
        Carry.shared.pull(item(), from: drag.startLocation, to: drag.location)
        if !isSource { isSource = true }
    }
    private func release() {
        isSource = false
        Carry.shared.release()
    }
}

/// Tells the drags where the page is.
struct PageFrame: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        let _ = Carry.shared.gap = app.settings.choices.gapWidth
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Carry.shared.page = $0 }
            .onAppear { Carry.shared.openQueue = { [app] in if !app.queueIsShown { app.perform(.toggleQueue) } } }
    }
}

private struct TakesSongs: ViewModifier {
    let given: UUID?
    let accepts: Bool
    let over: (CGPoint) -> Void, leave: () -> Void, landing: () -> CGPoint?, drop: ([Track]) -> Void
    @State private var own = Carry.Owner()
    @State private var frame = CGRect.zero
    func body(content: Content) -> some View {
        let id = given ?? own.id
        // What is called is always from the newest drawing, because a list's rows change.
        let _ = Carry.shared.places[id] = Carry.Spot(frame: frame, accepts: accepts, isList: given != nil, over: over, leave: leave, landing: landing, drop: drop, owner: own)
        content
            .onGeometryChange(for: CGRect.self) { space in
                let all = space.frame(in: .global)
                // The part that can be seen, for a row in a list that scrolls.
                return space.bounds(of: .scrollView).map { all.intersection($0.offsetBy(dx: all.minX, dy: all.minY)) } ?? all
            } action: { frame = $0 }
            .onDisappear { Carry.shared.places[id] = nil }
    }
}

/// What is being carried, above everything else in the window.
struct CarriedView: View {
    private let carry = Carry.shared
    var body: some View {
        if let item = carry.item {
            CarriedSong(cover: item.cover, coverName: item.coverName, title: item.title, detail: item.detail, count: item.count, isUp: carry.isUp)
                .opacity(carry.isUp ? 1 : 0)
                .modifier(Carried(at: carry.place))
        }
    }
}

/// A song or an album on its way: small, and over a narrow list as wide as its rows, so that its name isn't cut.
struct CarriedSong: View {
    let cover: CoverID?
    let coverName: String, title: String, detail: String
    let count: Int
    let isUp: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        HStack(spacing: 12) {
            CoverArt(cover: cover, name: coverName, size: .row).frame(width: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
        }
        // As wide as a row it must not grow, or it would hang over the card's edge.
        .padding(.horizontal, 10).frame(width: Carry.shared.list?.width ?? Carry.width, height: 60)
        .liftedLook(isUp: isUp, count: count, isStill: isStill || Carry.shared.list != nil)
        .nudged(by: Carry.shared.drops, grows: Carry.shared.list == nil)
    }
}
/// Near the pointer, and whole at the window's edge. Over a narrow list it lies exactly in the column of its rows.
struct Carried: ViewModifier {
    let at: CGPoint
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content
            // Two steps, so that the pointer's way up and down doesn't cut short the move to the side.
            .offset(x: Carry.shared.list?.minX ?? max(8, min(at.x - 40, app.windowSize.width - Carry.width - 18)))
            .offset(y: at.y - 30)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
