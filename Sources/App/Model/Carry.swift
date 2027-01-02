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
        var over: (CGPoint) -> Void = { _ in }
        var leave: () -> Void = {}
        /// Where the songs fly to. Nil if they fade where they are.
        var landing: () -> CGPoint? = { nil }
        /// The songs, and a word for when they are there.
        var drop: ([Track]) -> Void = { _ in }
    }

    private(set) var item: Item?
    /// The pointer. Only the carried row reads it.
    private(set) var place = CGPoint.zero
    private(set) var isUp = false
    /// Over something that doesn't take songs.
    private(set) var isRefused = false
    /// How many songs are on their way, also if a list shows them itself.
    private(set) var count = 0
    @ObservationIgnored var spots: [UUID: Spot] = [:]
    /// Set while a list moves its own songs, so that they don't land in it twice.
    @ObservationIgnored private var source: UUID?
    @ObservationIgnored private var target: UUID?
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var isIgnored = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var generation = 0

    var isOver: Bool { target != nil }

    // MARK: From a list or a cover

    func pull(_ item: @autoclosure () -> Item?, from start: CGPoint, to now: CGPoint) {
        if isIgnored { return }
        if self.item == nil || !isUp {
            guard let new = item() else { isIgnored = true; return }
            generation += 1
            (self.item, self.start, place, count) = (new, start, now, new.count)
            withAnimation(DS.Motion.lift) { isUp = true }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                MainActor.assumeIsolated { Carry.shared.cancel() }
                return nil
            }
        }
        place = now
        aim(now)
    }
    func release() {
        defer { isIgnored = false }
        guard isUp, let item else { return }
        guard let id = target, let spot = spots[id], spot.accepts else { return flyBack() }
        stop()
        let now = generation
        withAnimation(DS.Motion.land, completionCriteria: .logicallyComplete) { if let point = spot.landing() { place = point }; isUp = false } completion: {
            guard self.generation == now else { return }
            Task {
                let songs = await item.load()
                if !songs.isEmpty { spot.drop(songs) }
                self.end()
            }
        }
    }
    private func cancel() {
        isIgnored = true
        flyBack()
    }
    private func flyBack() {
        stop()
        leave()
        let now = generation
        withAnimation(.easeOut(duration: 0.25), completionCriteria: .logicallyComplete) { place = start; isUp = false } completion: { if self.generation == now { self.end() } }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
    private func end() {
        leave()
        (item, count) = (nil, 0)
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
    func letGo() { leave(); (source, count) = (nil, 0) }

    private func aim(_ point: CGPoint) {
        // The smallest of those that lie above each other: the list and not its card.
        let id = spots.filter { $0.value.frame.contains(point) && $0.key != source }.min { $0.value.frame.width * $0.value.frame.height < $1.value.frame.width * $1.value.frame.height }?.key
        if id != target { leave(); target = id }
        let isRefused = id.flatMap { spots[$0] }?.accepts != true
        if self.isRefused != isRefused { withAnimation(DS.Motion.hover) { self.isRefused = isRefused } }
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
    func body(content: Content) -> some View {
        content
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global, inputKinds: [.pointer, .indirectTouch, .pencil])
                .onChanged { Carry.shared.pull(item(), from: $0.startLocation, to: $0.location) }.onEnded { _ in Carry.shared.release() })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.25, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global, inputKinds: .directTouch))
                .onChanged { if case .second(true, let drag?) = $0 { Carry.shared.pull(item(), from: drag.startLocation, to: drag.location) } }.onEnded { _ in Carry.shared.release() })
    }
}

private struct TakesSongs: ViewModifier {
    let given: UUID?
    let accepts: Bool
    let over: (CGPoint) -> Void, leave: () -> Void, landing: () -> CGPoint?, drop: ([Track]) -> Void
    @State private var own = UUID()
    @State private var frame = CGRect.zero
    func body(content: Content) -> some View {
        let id = given ?? own
        // What is called is always from the newest drawing, because a list's rows change.
        let _ = Carry.shared.spots[id] = Carry.Spot(frame: frame, accepts: accepts, over: over, leave: leave, landing: landing, drop: drop)
        content
            .onGeometryChange(for: CGRect.self) { space in
                let all = space.frame(in: .global)
                // The part that can be seen, for a row in a list that scrolls.
                return space.bounds(of: .scrollView).map { all.intersection($0.offsetBy(dx: all.minX, dy: all.minY)) } ?? all
            } action: { frame = $0 }
            .onDisappear { Carry.shared.spots[id] = nil }
    }
}

/// What is being carried, above everything else in the window.
struct CarriedView: View {
    private let carry = Carry.shared
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        if let item = carry.item {
            HStack(spacing: 12) {
                CoverArt(cover: item.cover, name: item.coverName, size: .row).frame(width: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                    Text(item.detail).font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(width: Carry.width, height: 60)
            .liftedLook(isUp: carry.isUp, count: item.count, isStill: isStill)
            .opacity(!carry.isUp ? 0 : carry.isRefused ? 0.5 : 1)
            // It stays whole at the window's edge.
            .offset(x: max(8, min(carry.place.x - 40, app.windowSize.width - Carry.width - 18)), y: carry.place.y - 30)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
