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
    var sections: [Double]
    var seconds: Double
    var clock: SongClock
    var scrubbing: Double?
    var accent: Color
    var isUpright = false
    var scrub: (Double) -> Void
    var endScrub: () -> Void
    var skip: (Double) -> Void

    func makeNSView(context: Context) -> WaveView { WaveView() }
    func updateNSView(_ view: WaveView, context: Context) { view.show(self) }
}

final class WaveView: NSView {
    private let rest = CAShapeLayer(), played = CAShapeLayer(), cut = CALayer(), head = CALayer(), marks = CAShapeLayer()
    private var now: WaveBar?
    private var drawn: (size: CGSize, wave: [Float], sections: [Double], seconds: Double)?
    private var grip: (point: CGPoint, seconds: Double)?
    private var swipe = 0.0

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
        rest.fillColor = NSColor.white.withAlphaComponent(0.3).cgColor
        marks.fillColor = NSColor.white.withAlphaComponent(0.62).cgColor
        for part in [rest, played, marks, head] { part.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "fillColor": NSNull()]; root.addSublayer(part) }
        cut.actions = ["position": NSNull(), "bounds": NSNull()]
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
        played.fillColor = NSColor(new.accent).cgColor
        head.shadowColor = NSColor(new.accent).cgColor
        drawBars()
        place()
    }
    override func layout() { super.layout(); drawBars(); place() }

    private var isUpright: Bool { now?.isUpright ?? false }
    private var length: Double { isUpright ? bounds.height : bounds.width }

    private func drawBars() {
        guard let now, bounds.width > 4, bounds.height > 4 else { return }
        if let drawn, drawn.size == bounds.size, drawn.wave == now.wave, drawn.sections == now.sections, drawn.seconds == now.seconds { return }
        drawn = (bounds.size, now.wave, now.sections, now.seconds)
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
        for part in [rest, played] { part.frame = bounds; part.path = path }
        let ticks = CGMutablePath()
        if now.seconds > 0 {
            for start in now.sections.dropFirst() {
                let x = start / now.seconds * length
                ticks.addRoundedRect(in: isUpright ? CGRect(x: 0, y: x, width: 10, height: 1) : CGRect(x: x, y: 0, width: 1, height: 10), cornerWidth: 0.5, cornerHeight: 0.5)
            }
        }
        marks.frame = bounds
        marks.path = ticks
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
        setAccessibilityValue("\(Int(at)) seconds of \(Int(seconds))")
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

    // MARK: Fingers, mouse and trackpad

    private func seconds(_ point: CGPoint) -> Double { (isUpright ? point.y : point.x) / max(length, 1) * (now?.seconds ?? 0) }
    override func mouseDown(with event: NSEvent) {
        guard let now, now.clock.item != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        grip = (point, seconds(point))
        now.scrub(seconds(point))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let now, let old = grip else { return }
        let point = convert(event.locationInWindow, from: nil)
        // Away from the bar, the same movement counts for less.
        let away = isUpright ? max(0, -point.x, point.x - bounds.width) : max(0, -point.y, point.y - bounds.height)
        let step = isUpright ? point.y - old.point.y : point.x - old.point.x
        let target = old.seconds + step / max(length, 1) * now.seconds / (1 + away / 40)
        grip = (point, min(max(target, 0), now.seconds))
        now.scrub(target)
    }
    override func mouseUp(with event: NSEvent) { if grip != nil { grip = nil; now?.endScrub() } }
    override func scrollWheel(with event: NSEvent) {
        let delta = isUpright ? event.scrollingDeltaY : event.scrollingDeltaX
        if event.phase == .began { swipe = 0 }
        guard event.momentumPhase == [], event.phase != [] else { return }
        swipe += delta
        // A swipe of two fingers moves ten seconds.
        if abs(swipe) > 60 { now?.skip(swipe > 0 ? 10 : -10); swipe = 0 }
    }
}
