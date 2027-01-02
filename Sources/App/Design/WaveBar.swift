import AppKit
import LivingColor
import Playback
import QuartzCore
import Shared
import SwiftUI

/// The song's loudness as rounded bars, or flat bars for songs that can't be measured.
///
/// The played part is a mask that Core Animation moves by itself from now to the end of the song, so the app
/// does nothing at all while a song simply plays.
struct WaveBar: NSViewRepresentable {
    var wave: [Float]
    var seconds: Double
    var clock: SongClock
    var scrubbing: Double?
    /// It should play, and there is no sound yet: a light goes across.
    var isWaiting = false
    var accent: Color
    var isUpright = false
    var scrub: (Double) -> Void
    var endScrub: () -> Void
    var skip: (Double) -> Void

    func makeNSView(context: Context) -> WaveView { WaveView() }
    func updateNSView(_ view: WaveView, context: Context) { view.show(self) }
}

final class WaveView: NSView {
    private let rest = CAShapeLayer(), played = CAShapeLayer(), cut = CALayer(), head = CALayer()
    /// The bars again, seen only where the light is that goes across while the song is being started.
    private let sweep = CAShapeLayer(), light = CALayer()
    private var now: WaveBar?
    private var drawn: (size: CGSize, wave: [Float], seconds: Double)?
    private var grip: (point: CGPoint, seconds: Double)?
    /// Two fingers on the trackpad: where they have brought the song, and how far they went. It follows them once they really move.
    private var swipe: (seconds: Double, way: Double, isOn: Bool)?
    private let feel = Feel()
    /// Where a click would go: a thin line and its time, only while the pointer is there.
    private let aim = CALayer(), aimTime = CATextLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = CALayer()
        layer = root
        cut.backgroundColor = .white
        cut.anchorPoint = .zero
        played.mask = cut
        head.backgroundColor = .white
        (head.shadowOpacity, head.shadowRadius, head.shadowOffset) = (1, 7, .zero)
        light.backgroundColor = .white
        light.anchorPoint = .zero
        (sweep.mask, sweep.isHidden) = (light, true)
        for part in [rest, played, sweep, head] { part.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "fillColor": NSNull()]; root.addSublayer(part) }
        aim.backgroundColor = NSColor.white.withAlphaComponent(0.8).cgColor
        (aimTime.fontSize, aimTime.alignmentMode, aimTime.cornerRadius) = (12, .center, 7)
        aimTime.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        aimTime.foregroundColor = .white
        aimTime.backgroundColor = NSColor(white: 0.08, alpha: 0.96).cgColor
        for part in [aim, aimTime] { (part.isHidden, part.zPosition) = (true, 2); part.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull()]; root.addSublayer(part) }
        for part in [cut, light] { part.actions = ["position": NSNull(), "bounds": NSNull()] }
        paintRest()
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Progress")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ new: WaveBar) {
        now = new
        for part in [played, sweep] { part.fillColor = NSColor(new.accent).cgColor }
        head.shadowColor = NSColor(new.accent).cgColor
        drawBars()
        place()
        showWaiting()
    }
    /// Increase Contrast was switched.
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paintRest() }
    private func paintRest() {
        effectiveAppearance.performAsCurrentDrawingAppearance { rest.fillColor = NSColor(aim.isHidden ? DS.Ink.waveRest : DS.Ink.waveLit).cgColor }
    }
    override func layout() { super.layout(); drawBars(); place(); showWaiting() }

    private var isUpright: Bool { now?.isUpright ?? false }
    private var length: Double { isUpright ? bounds.height : bounds.width }

    private func drawBars() {
        guard let now, bounds.width > 4, bounds.height > 4 else { return }
        if let drawn, drawn.size == bounds.size, drawn.wave == now.wave, drawn.seconds == now.seconds { return }
        drawn = (bounds.size, now.wave, now.seconds)
        let across = (isUpright ? bounds.width : bounds.height - 12), path = CGMutablePath()
        func add(_ start: Double, _ thick: Double, _ height: Double) {
            let side = (across - height) / 2
            let rect = isUpright ? CGRect(x: side, y: start, width: height, height: thick) : CGRect(x: start, y: 12 + side, width: thick, height: height)
            let round = min(rect.width, rect.height) / 2
            path.addRoundedRect(in: rect, cornerWidth: round, cornerHeight: round)
        }
        if now.wave.isEmpty { for i in 0..<max(1, Int(length / 6)) { add(Double(i) * 6, 3, across * 0.34) } } else {
            let step = 6.0, count = max(1, Int(length / step)), top = max(now.wave.max() ?? 1, 0.001)
            for i in 0..<count {
                let from = i * now.wave.count / count, to = max(from + 1, (i + 1) * now.wave.count / count)
                let value = now.wave[from..<min(to, now.wave.count)].max() ?? 0
                add(Double(i) * step, 3, across * (0.3 + 0.7 * Double(value / top)))
            }
        }
        for part in [rest, played, sweep] { part.frame = bounds; part.path = path }
    }

    /// Core Animation moves the light by itself. It begins late, because most songs are there before anybody waits for them.
    /// With Reduce Motion the bars glow and fade in their place.
    var isShowingWait: Bool { !sweep.isHidden }
    private func showWaiting() {
        let isOn = now?.isWaiting == true, isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard isOn, length > 4 else {
            if !sweep.isHidden { light.removeAllAnimations(); sweep.removeAllAnimations(); sweep.isHidden = true }
            return
        }
        let part = isStill ? length : length * 0.3, size = isUpright ? CGSize(width: bounds.width, height: part) : CGSize(width: part, height: bounds.height)
        guard sweep.isHidden || light.bounds.size != size else { return }
        sweep.isHidden = false
        (light.bounds, light.position) = (CGRect(origin: .zero, size: size), isStill ? .zero : isUpright ? CGPoint(x: 0, y: -part) : CGPoint(x: -part, y: 0))
        let run = CABasicAnimation(keyPath: isStill ? "opacity" : isUpright ? "position.y" : "position.x")
        (run.fromValue, run.toValue, run.duration) = (isStill ? 0 : -part, isStill ? 0.7 : length, DS.Motion.sweep)
        (run.repeatCount, run.autoreverses, run.fillMode) = (.infinity, isStill, .backwards)
        run.beginTime = CACurrentMediaTime() + DS.Motion.sweepWait
        run.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        run.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        light.removeAllAnimations()
        light.add(run, forKey: "run")
    }

    /// Puts the mask where the song is, and lets it run if the song does.
    private func place() {
        guard let now else { return }
        for part in [cut, head] { part.removeAllAnimations() }
        let seconds = max(now.seconds, 0.001), at = now.scrubbing ?? now.clock.seconds(), start = min(max(at / seconds, 0), 1) * length
        let thick = 8.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cut.bounds = CGRect(origin: .zero, size: isUpright ? CGSize(width: bounds.width, height: length) : CGSize(width: length, height: bounds.height))
        head.bounds = isUpright ? CGRect(x: 0, y: 0, width: bounds.width, height: thick) : CGRect(x: 0, y: 0, width: thick, height: max(0, bounds.height - 12))
        head.cornerRadius = thick / 2
        head.isHidden = now.clock.item == nil
        cut.position = isUpright ? CGPoint(x: 0, y: start - length) : CGPoint(x: start - length, y: 0)
        head.position = isUpright ? CGPoint(x: bounds.width / 2, y: start) : CGPoint(x: start, y: 12 + (bounds.height - 12) / 2)
        CATransaction.commit()
        guard now.clock.isRunning, now.scrubbing == nil, at < seconds else { return }
        let key = isUpright ? "position.y" : "position.x"
        for (part, end) in [(cut, 0), (head, length)] {
            let run = CABasicAnimation(keyPath: key)
            (run.fromValue, run.toValue, run.duration) = (start - (part === cut ? length : 0), end, seconds - at)
            run.fillMode = .forwards
            run.isRemovedOnCompletion = false
            // Less than a point a second, so it needs few pictures.
            run.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
            part.add(run, forKey: "run")
        }
    }

    /// Asked for when it is read, so it is never an old place.
    override func accessibilityValue() -> Any? {
        guard let now, now.clock.item != nil else { return "Nothing playing" }
        if now.isWaiting { return "Starting" }
        func words(_ seconds: Double) -> String { Duration.seconds(seconds.rounded(.down)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)) }
        let at = max(0, now.scrubbing ?? now.clock.seconds())
        return now.seconds > 0 ? "\(words(min(at, now.seconds))) of \(words(now.seconds))" : words(at)
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { point(at: event) }
    override func mouseMoved(with event: NSEvent) { point(at: event) }
    override func mouseExited(with event: NSEvent) { point(at: nil) }

    private func point(at event: NSEvent?) {
        let isOn = event != nil && now?.clock.item != nil
        (aim.isHidden, aimTime.isHidden) = (!isOn, !isOn)
        paintRest()
        guard isOn, let event else { return }
        let place = convert(event.locationInWindow, from: nil), size = CGSize(width: 46, height: 18)
        aimTime.contentsScale = window?.backingScaleFactor ?? 2
        aimTime.string = clockText(min(max(seconds(place), 0), now?.seconds ?? 0))
        if isUpright {
            aim.frame = CGRect(x: 0, y: place.y, width: bounds.width, height: 1.5)
            aimTime.frame = CGRect(origin: CGPoint(x: (bounds.width - size.width) / 2, y: place.y > 24 ? place.y - 22 : place.y + 6), size: size)
        } else {
            aim.frame = CGRect(x: place.x, y: 12, width: 1.5, height: max(0, bounds.height - 12))
            aimTime.frame = CGRect(origin: CGPoint(x: min(max(place.x - size.width / 2, 0), max(0, bounds.width - size.width)), y: -6), size: size)
        }
    }

    override func isAccessibilityEnabled() -> Bool { now?.clock.item != nil }
    override func accessibilityPerformIncrement() -> Bool { skipBySpeech(10) }
    override func accessibilityPerformDecrement() -> Bool { skipBySpeech(-10) }
    private func skipBySpeech(_ seconds: Double) -> Bool {
        guard let now, now.clock.item != nil else { return false }
        now.skip(seconds)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    // MARK: Fingers, mouse and trackpad

    private func seconds(_ point: CGPoint) -> Double { (isUpright ? point.y : point.x) / max(length, 1) * (now?.seconds ?? 0) }
    override func mouseDown(with event: NSEvent) {
        guard let now, now.clock.item != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        grip = (point, seconds(point))
        feel.begin(.song, at: min(max(seconds(point), 0), now.seconds))
        now.scrub(seconds(point))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let now, let old = grip else { return }
        let point = convert(event.locationInWindow, from: nil)
        // Away from the bar, the same movement counts for less.
        let away = isUpright ? max(0, -point.x, point.x - bounds.width) : max(0, -point.y, point.y - bounds.height)
        self.point(at: event)
        let step = isUpright ? point.y - old.point.y : point.x - old.point.x
        let target = old.seconds + step / max(length, 1) * now.seconds / (1 + away / 40)
        grip = (point, min(max(target, 0), now.seconds))
        now.scrub(target)
        feel.move(to: min(max(target, 0), now.seconds), "progress")
    }
    override func mouseUp(with event: NSEvent) { if grip != nil { grip = nil; now?.endScrub() } }
    override func scrollWheel(with event: NSEvent) {
        guard let now, now.clock.item != nil, now.seconds > 0, event.momentumPhase == [] else { return }
        if event.phase == .began { swipe = (now.clock.seconds(), 0, false) }
        if event.phase == .ended || event.phase == .cancelled {
            if swipe?.isOn == true { now.endScrub() }
            swipe = nil
            return
        }
        guard var swipe, event.phase != [] else { return }
        let delta = isUpright ? event.scrollingDeltaY : event.scrollingDeltaX
        swipe.way += delta
        if !swipe.isOn, abs(swipe.way) > 4 {
            swipe.isOn = true
            feel.begin(.song, at: swipe.seconds)
        }
        if swipe.isOn {
            // 60 points are ten seconds.
            swipe.seconds = min(max(swipe.seconds + delta / 6, 0), now.seconds)
            now.scrub(swipe.seconds)
            feel.move(to: swipe.seconds, "progress")
        }
        self.swipe = swipe
    }
}
