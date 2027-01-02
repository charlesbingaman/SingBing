import SwiftUI

extension View {
    /// SingBing's own scroll bar for the list or page inside: only a thumb, there while it scrolls. `outset` is how far
    /// the card's edge lies beside the list. The content fades out at the top and bottom unless it has glass of its own,
    /// which a mask would cut off from what lies behind it. `pulled` is called while somebody moves the thumb.
    /// A page that scrolls by itself brings its own `position`.
    func ownScrollBar(outset: Double = 0, fades: Bool = true, foot: Double = DS.Size.fade, position: Binding<ScrollPosition>? = nil, pulled: @escaping () -> Void = {}) -> some View {
        modifier(OwnScrollBar(outset: outset, fades: fades, foot: foot, pulled: pulled, given: position))
    }
    /// For a list that fills the page without a card: at its very edge, so that the times beside it stay free.
    func pageScrollBar(fades: Bool = true) -> some View { ownScrollBar(outset: DS.Size.barEdge, fades: fades) }
}

/// Where a list is. Only the thumb and the fade read it, so that the list itself stands still while it scrolls.
@MainActor @Observable private final class Scrolled {
    struct Place: Equatable { var offset: Double, all: Double, seen: Double }
    private(set) var offset = 0.0
    private(set) var all = 0.0
    private(set) var seen = 0.0
    private(set) var isShown = false
    @ObservationIgnored var isHeld = false { didSet { if !isHeld, oldValue { moved() } } }
    @ObservationIgnored private var last = ContinuousClock.now
    @ObservationIgnored private var wait: Task<Void, Never>?

    var most: Double { max(all - seen, 0) }
    func update(_ new: Place) {
        // A list that only grows or is shown for the first time doesn't scroll.
        let isMove = abs(new.offset - offset) > 0.5 && new.all == all && new.seen == seen
        if offset != new.offset { offset = new.offset }
        if all != new.all { all = new.all }
        if seen != new.seen { seen = new.seen }
        if isMove, most > 1 { moved() }
    }
    private func moved() {
        last = .now
        if !isShown { withAnimation(DS.Motion.hover) { isShown = true } }
        guard wait == nil else { return }
        wait = Task { [weak self] in
            while let self {
                let end = self.last + .seconds(DS.Motion.barStay)
                if self.isHeld { self.wait = nil; return }
                if ContinuousClock.now >= end { self.wait = nil; withAnimation(DS.Motion.hoverOut) { self.isShown = false }; return }
                try? await Task.sleep(until: end, clock: .continuous)
            }
        }
    }
}

private struct OwnScrollBar: ViewModifier {
    let outset: Double
    let fades: Bool
    let foot: Double
    let pulled: () -> Void
    let given: Binding<ScrollPosition>?
    @State private var place = Scrolled()
    @State private var own = ScrollPosition()
    func body(content: Content) -> some View {
        let position = given ?? $own
        return content
            .scrollIndicators(.never)
            .scrollPosition(position)
            .onScrollGeometryChange(for: Scrolled.Place.self) { .init(offset: $0.contentOffset.y + $0.contentInsets.top, all: $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom, seen: $0.containerSize.height) } action: { _, new in place.update(new) }
            .mask { if fades { Fade(place: place, foot: foot) } else { Rectangle() } }
            .overlay(alignment: .topTrailing) { Thumb(place: place) { pulled(); position.wrappedValue.scrollTo(y: $0) }.offset(x: outset) }
    }
}

/// Opaque in the middle. At an edge the content fades only if there is more beyond it.
private struct Fade: View {
    let place: Scrolled
    let foot: Double
    var body: some View {
        let top = min(max(place.offset, 0) / DS.Size.fade, 1), bottom = min(max(place.most - place.offset, 0) / foot, 1)
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(1 - top), .black], startPoint: .top, endPoint: .bottom).frame(height: DS.Size.fade)
            Rectangle()
            LinearGradient(colors: [.black, .black.opacity(1 - bottom)], startPoint: .top, endPoint: .bottom).frame(height: foot)
        }
    }
}

private struct Thumb: View {
    let place: Scrolled
    let scroll: (Double) -> Void
    @State private var isHovered = false
    @State private var start: Double?
    var body: some View {
        let track = max(place.seen - DS.Size.barEdge * 2, 0), length = min(max(track * place.seen / max(place.all, 1), DS.Size.barLeast), track)
        let way = max(track - length, 1), top = DS.Size.barEdge + way * min(max(place.offset / max(place.most, 1), 0), 1), isLit = isHovered || start != nil
        if place.most > 1, track > DS.Size.barLeast {
            Capsule(style: .circular).fill(isLit ? DS.Ink.barLit : DS.Ink.bar).frame(width: isLit ? DS.Size.barWide : DS.Size.bar, height: length)
                .padding(.trailing, DS.Size.barEdge)
                // Wider than it looks, so that it can be caught.
                .frame(width: DS.Size.barWide + DS.Size.barEdge * 2, alignment: .trailing).contentShape(Rectangle())
                .onHover { isHovered = $0; place.isHeld = $0 || start != nil }
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { drag in
                    if start == nil { start = place.offset; place.isHeld = true }
                    scroll(min(max((start ?? 0) + drag.translation.height * place.most / way, 0), place.most))
                }.onEnded { _ in start = nil; place.isHeld = isHovered })
                .animation(DS.Motion.hover, value: isLit)
                .offset(y: top)
                .opacity(place.isShown ? 1 : 0).allowsHitTesting(place.isShown).accessibilityHidden(true)
        }
    }
}
