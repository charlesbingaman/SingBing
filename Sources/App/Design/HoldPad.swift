import AppKit
import SwiftUI

/// Lies over a large visualizer: a press that stays still goes inside the song, and a double click is the full-screen view.
struct HoldPad: NSViewRepresentable {
    /// False where the song can't be opened. Then the ring goes out a third of the way.
    let canOpen: Bool
    let open: () -> Void
    let refuse: () -> Void
    let double: () -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) { (pad.canOpen, pad.open, pad.refuse, pad.double) = (canOpen, open, refuse, double) }

    final class Pad: NSView {
        static let wait = 0.35, radius = 30.0, slack = 14.0
        var canOpen = true, open: () -> Void = {}, refuse: () -> Void = {}, double: () -> Void = {}
        private let track = CAShapeLayer(), ring = CAShapeLayer()
        private var start: NSPoint?, hold: Task<Void, Never>?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (one, light) in [(track, 0.14), (ring, 1)] {
                (one.fillColor, one.strokeColor, one.lineWidth, one.lineCap, one.opacity) = (nil, CGColor(gray: 1, alpha: light), 2, .round, 0)
                layer?.addSublayer(one)
            }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { false }

        override func mouseDown(with event: NSEvent) {
            let at = convert(event.locationInWindow, from: nil)
            start = at
            let path = CGMutablePath()
            path.addArc(center: at, radius: Self.radius, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
            let part = canOpen ? 1.0 : 1.0 / 3
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for one in [track, ring] { one.removeAllAnimations(); one.path = path; one.opacity = 1 }
            ring.strokeEnd = part
            CATransaction.commit()
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            (draw.fromValue, draw.toValue, draw.duration) = (0, part, Self.wait * part)
            ring.add(draw, forKey: "draw")
            hold = Task { [weak self] in
                // The full wait also where the ring stops early, or an ordinary click would already count as a hold.
                guard (try? await Task.sleep(for: .seconds(Self.wait))) != nil, let self else { return }
                self.hide()
                self.canOpen ? self.open() : self.refuse()
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let at = convert(event.locationInWindow, from: nil)
            if hypot(at.x - start.x, at.y - start.y) > Self.slack { hide() }
        }
        override func mouseUp(with event: NSEvent) {
            let wasHeld = start != nil
            hide()
            if wasHeld, event.clickCount == 2 { double() }
        }
        private func hide() {
            hold?.cancel(); hold = nil; start = nil
            // Gone with the Mac's own short fade.
            for one in [track, ring] { one.opacity = 0 }
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { hide() } }
    }
}
