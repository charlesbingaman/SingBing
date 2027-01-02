import AppKit
import SwiftUI

extension View {
    /// The one thumb that lies under the chosen word of a bar and slides to the next. Each word says where it is with `thumbPlace`.
    func slidingThumb(_ mover: ThumbMover, at selected: some Hashable) -> some View {
        backgroundPreferenceValue(ThumbPlaces.self) { places in
            GeometryReader { space in ThumbLayer(mover: mover, frames: places.mapValues { space[$0] }, selected: AnyHashable(selected)) }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
    func thumbPlace(_ id: some Hashable) -> some View { anchorPreference(key: ThumbPlaces.self, value: .bounds) { [AnyHashable(id): $0] } }
}
private struct ThumbPlaces: PreferenceKey {
    static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// Moves a thumb in the moment of the click. Whatever the choice changes may keep the main thread busy for several frames,
/// and a movement that waited for it, or was drawn by it, would jump. The system's own animator draws this one.
@MainActor final class ThumbMover {
    fileprivate weak var view: ThumbView?
    func go(to id: some Hashable) { view?.go(to: AnyHashable(id)) }
}

private struct ThumbLayer: NSViewRepresentable {
    let mover: ThumbMover
    let frames: [AnyHashable: CGRect]
    let selected: AnyHashable
    @Environment(\.accessibilityReduceMotion) private var isStill
    func makeNSView(context: Context) -> ThumbView { ThumbView() }
    func updateNSView(_ view: ThumbView, context: Context) {
        mover.view = view
        view.show(frames, selected: selected, isStill: isStill)
    }
}

private final class ThumbView: NSView {
    private let pill = CALayer()
    private var frames: [AnyHashable: CGRect] = [:]
    private var selected: AnyHashable?
    /// Where a click sent it, until the app has chosen that, too.
    private var wanted: AnyHashable?
    private var shown: AnyHashable?
    private var isStill = false
    private var clicks = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        pill.cornerCurve = .circular
        pill.backgroundColor = CGColor(gray: 1, alpha: DS.Light.of(isHovered: false, isPressed: false, isSelected: true))
        pill.opacity = 0
        layer?.addSublayer(pill)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ frames: [AnyHashable: CGRect], selected: AnyHashable, isStill: Bool) {
        (self.frames, self.selected, self.isStill) = (frames, selected, isStill)
        if selected == wanted { wanted = nil }
        place(at: wanted ?? selected)
    }
    func go(to id: AnyHashable) {
        guard frames[id] != nil, id != shown else { return }
        wanted = id
        clicks += 1
        place(at: id)
        // To the screen now, before the work that the choice brings.
        CATransaction.flush()
        // The app may have declined.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, clicks] in
            guard let self, clicks == self.clicks, wanted != nil else { return }
            wanted = nil
            if let selected { place(at: selected) }
        }
    }

    private func place(at id: AnyHashable) {
        let isNew = id != shown, wasSeen = shown != nil
        shown = frames[id] == nil ? nil : id
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let frame = frames[id] else {
            if pill.opacity != 0 { fade(from: 1); pill.opacity = 0 }
            return
        }
        let now = pill.presentation(), center = CGPoint(x: frame.midX, y: frame.midY)
        let old = (place: now?.position ?? pill.position, size: now?.bounds.size ?? pill.bounds.size)
        guard isNew || pill.position != center || pill.bounds.size != frame.size else { return }
        pill.bounds.size = frame.size
        pill.position = center
        pill.cornerRadius = min(frame.width, frame.height) / 2
        pill.opacity = 1
        if !isNew {
            // Only the bar itself changed its size.
            pill.removeAllAnimations()
        } else if !wasSeen || isStill {
            if window != nil { fade(from: 0) }
        } else {
            move("position", from: NSValue(point: old.place))
            move("bounds.size", from: NSValue(size: old.size))
            stretch(over: abs(center.x - old.place.x))
        }
    }
    private func move(_ key: String, from: NSValue) {
        let spring = CASpringAnimation(perceptualDuration: DS.Motion.moveTime, bounce: 1 - DS.Motion.moveDamping)
        (spring.keyPath, spring.fromValue, spring.duration) = (key, from, spring.settlingDuration)
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        pill.add(spring, forKey: key)
    }
    /// Like a drop: on its way it is a little longer and flatter, and round again where it stops.
    private func stretch(over way: Double) {
        let more = min(way / 800, 0.16), drop = CAKeyframeAnimation(keyPath: "transform")
        drop.values = [CATransform3DIdentity, CATransform3DMakeScale(1 + more, 1 - more / 2, 1), CATransform3DIdentity]
        (drop.keyTimes, drop.duration) = ([0, 0.4, 1], DS.Motion.moveTime)
        drop.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        drop.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        pill.add(drop, forKey: "transform")
    }
    private func fade(from: Float) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.duration, fade.timingFunction) = (from, 0.2, CAMediaTimingFunction(name: .easeOut))
        pill.add(fade, forKey: "opacity")
    }
}
