import AppKit
import QuartzCore
import SwiftUI

/// The black stage of Karaoke and Inside the Song: light below, fingers and the mouse above.
/// A frame is only drawn while something moves and can be seen.
struct StageCanvas: NSViewRepresentable {
    let stage: SongStage
    /// Read where this view is made, so that each of these changes starts the frames again.
    let wakeFor: [AnyHashable]
    let isStill: Bool
    func makeNSView(context: Context) -> StageCanvasView { StageCanvasView(stage) }
    func updateNSView(_ view: StageCanvasView, context: Context) { stage.isStill = isStill; view.wake() }
    static func dismantleNSView(_ view: StageCanvasView, coordinator: ()) { view.stop() }
}

final class StageCanvasView: NSView {
    let stage: SongStage
    private(set) var painter: StagePainter?
    private var link: CADisplayLink?, last = 0.0
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    /// For measuring: pictures so far, and those that came too late.
    private(set) var frames = 0, late = 0

    init(_ stage: SongStage) {
        self.stage = stage
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        allowedTouchTypes = [.direct]
        stage.wake = { [weak self] in self?.wake() }
        Task { [weak self] in
            guard let press = await StagePainter.Press.shared.value, let self else { return }
            self.painter = StagePainter(press)
            self.metal.device = press.device
            self.wake()
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        (layer.pixelFormat, layer.framebufferOnly, layer.isOpaque, layer.maximumDrawableCount) = (StagePainter.format, true, true, 3)
        (layer.colorspace, layer.backgroundColor) = (CGColorSpace(name: CGColorSpace.sRGB), .black)
        return layer
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { false }
    override func layout() { super.layout(); resize() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
    private func resize() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        wake()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        link = displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(wake), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(letGoOfKeys), name: NSWindow.didResignKeyNotification, object: window)
    }
    func stop() { link?.invalidate(); link = nil; NotificationCenter.default.removeObserver(self) }
    @objc private func letGoOfKeys() { stage.letGoOfKeys() }
    @objc func wake() { if let link, link.isPaused { last = 0; link.isPaused = false } }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp, dt = last > 0 ? min(0.05, now - last) : 1 / 120
        if last > 0 { frames += 1; if now - last > 1.5 * (link.targetTimestamp - link.timestamp) { late += 1 } }
        last = now
        stage.scene.scale = Double(metal.contentsScale)
        stage.step(dt, size: bounds.size, at: now)
        let isSeen = window?.occlusionState.contains(.visible) == true
        if isSeen { painter?.draw(stage.bodies, stage.motion, stage.scene, on: metal) }
        // What follows a finger or flies gets every frame that the screen has. What only follows the music needs half of them.
        let rate: Float = stage.bodies.isMoving || stage.isTurning ? 120 : 60
        if link.preferredFrameRateRange.preferred != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: rate, preferred: rate) }
        if !stage.needsFrames || !isSeen { link.isPaused = true; last = 0 }
    }

    // MARK: Fingers and the mouse

    private func place(_ p: NSPoint) -> StagePoint {
        let room = stage.drawnRoom.width > 100 && stage.drawnRoom.height > 100 ? stage.drawnRoom : bounds
        return StagePoint(p.x - room.midX, (bounds.height - p.y) - room.midY)
    }
    private func point(_ event: NSEvent) -> StagePoint { place(convert(event.locationInWindow, from: nil)) }
    private var now: Double { CACurrentMediaTime() }
    /// A finger on the screen can also arrive as a mouse. Such a copy is left out by its time. Its subtype says nothing:
    /// macOS marks a trackpad's clicks the same way.
    private var lastTouch = -10.0, mouseIsDown = false

    override func mouseDown(with event: NSEvent) {
        // A field or a slider that had the keyboard gives it up, as with any other click.
        window?.makeFirstResponder(self)
        guard now - lastTouch > 0.35 else { return }
        if event.clickCount == 2, stage.doubleTap(point(event)) { return }
        mouseIsDown = true
        stage.down(0, point(event), now); point(to: point(event)); wake()
    }
    override func mouseDragged(with event: NSEvent) { if mouseIsDown { stage.move(0, point(event), now); wake() } }
    override func mouseUp(with event: NSEvent) { if mouseIsDown { mouseIsDown = false; stage.up(0, point(event), now); point(to: point(event)); wake() } }

    private func each(_ event: NSEvent, _ phase: NSTouch.Phase, _ body: (Int, StagePoint) -> Void) {
        for touch in event.touches(matching: phase, in: self) where touch.type == .direct {
            lastTouch = now
            if mouseIsDown { mouseIsDown = false; stage.forget(0) }
            body(touch.identity.hash | 1 << 40, place(touch.location(in: self)))
        }
        wake()
    }
    private var tap = (at: StagePoint.zero, time: -10.0)
    override func touchesBegan(with event: NSEvent) {
        each(event, .began) { id, p in
            let isSecond = now - tap.time < NSEvent.doubleClickInterval && (p - tap.at).size < 40
            tap = (p, isSecond ? -10 : now)
            if isSecond, stage.doubleTap(p) { return }
            stage.down(id, p, now)
        }
    }
    override func touchesMoved(with event: NSEvent) { each(event, .moved) { stage.move($0, $1, now) } }
    override func touchesEnded(with event: NSEvent) { each(event, .ended) { stage.up($0, $1, now) } }
    override func touchesCancelled(with event: NSEvent) { each(event, .cancelled) { id, _ in stage.forget(id) } }

    /// An open hand over what can be taken, so that it is clear that it can be.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { point(to: point(event)) }
    override func mouseExited(with event: NSEvent) { stage.hover(nil); NSCursor.arrow.set() }
    private func point(to p: StagePoint) {
        switch stage.hover(p) { case .nothing: NSCursor.arrow.set(); case .body: NSCursor.openHand.set(); case .held: NSCursor.closedHand.set(); case .spark: NSCursor.pointingHand.set() }
    }
}
