import AppKit
import Playback
import SwiftUI

/// Where pitches and levels lie in the plot.
struct PlotMap: Equatable {
    var size: CGSize
    var left: Double { EQSize.left }
    var right: Double { max(size.width - EQSize.right, left + 1) }
    var top: Double { EQSize.top }
    var bottom: Double { max(size.height - EQSize.bottom, top + 1) }
    func x(_ frequency: Double) -> Double { left + log2(frequency / 20) / log2(1000) * (right - left) }
    func frequency(_ x: Double) -> Double { 20 * pow(1000, (x - left) / (right - left)) }
    func y(_ gain: Double) -> Double { top + (bottom - top) * (0.5 - gain / (2 * EQSize.shown)) }
    func gain(_ y: Double) -> Double { (0.5 - (y - top) / (bottom - top)) * 2 * EQSize.shown }
    /// Kept inside the picture.
    func yInside(_ gain: Double) -> Double { y(min(max(gain, -14.5), 14.5)) }
    /// A level of the spectrum, in dBFS.
    func floor(_ level: Double) -> Double { bottom - min(max((level - EQSize.floor) / -EQSize.floor, 0), 1) * (bottom - top) * EQSize.spectrumShare }
    var columns: Int { max(1, Int((right - left + EQSize.pitch - EQSize.bar) / EQSize.pitch)) }
}

/// The plot of the equalizer: the sound, the curve over it, and the dots to pull.
struct EqualizerPlot: NSViewRepresentable {
    let desk: EqualizerDesk
    func makeNSView(context: Context) -> EqualizerPlotView { EqualizerPlotView(desk) }
    func updateNSView(_ view: EqualizerPlotView, context: Context) {}
    static func dismantleNSView(_ view: EqualizerPlotView, coordinator: ()) { view.close() }
}

final class EqualizerPlotView: NSView, TakesKeys {
    private let desk: EqualizerDesk
    let canvas = EqualizerCanvas()
    private var map = PlotMap(size: .zero)
    /// Everything that is written. It lies above the moving shapes.
    private let words = CALayer()
    private var axis: [CATextLayer] = []
    private var bandNumbers: [CATextLayer] = [], dotNumbers: [CATextLayer] = []
    private var levels: ArraySlice<CATextLayer> { axis[(Self.pitches.count + Self.gains.count)...].prefix(Self.levels.count) }
    private var curve: (number: Int, map: PlotMap, pitches: [Double], heights: [Double]) = (-1, PlotMap(size: .zero), [], [])
    /// What the words show. They are touched only when this changes.
    private struct Written: Equatable { var number: Int, look: EqualizerLook, held: EqualizerDesk.Hold?, selected: Int, equalizer: Equalizer, isLocked: Bool, map: PlotMap }
    private var written: Written?
    private let note = CALayer(), noteLine = CATextLayer(), noteDetail = CATextLayer()
    private var watching: (any NSObjectProtocol)?
    private var grab: (start: CGPoint, last: CGPoint, x: Double, y: Double, moved: Bool)?

    init(_ desk: EqualizerDesk) {
        self.desk = desk
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        addSubview(canvas)
        canvas.onReady = { [weak self] in self?.desk.wake() }
        canvas.paint = { [weak self] pen, size in self?.paint(&pen, size) }
        setUpWords()
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Equalizer curve")
        setAccessibilityHelp("Left and right arrows choose a band, up and down change its level, Shift with left or right its frequency, minus and plus its width.")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func makeBackingLayer() -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = .black
        (layer.cornerRadius, layer.cornerCurve, layer.masksToBounds) = (DS.Radius.panel, .continuous, true)
        return layer
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        map = PlotMap(size: bounds.size)
        if desk.scope.columns != map.columns { desk.scope.columns = map.columns }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        words.frame = bounds
        words.sublayers?.forEach { $0.contentsScale = window?.backingScaleFactor ?? 2 }
        for text in [noteLine, noteDetail] { text.contentsScale = window?.backingScaleFactor ?? 2 }
        placeAxis()
        CATransaction.commit()
        desk.wake()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watching.map(NotificationCenter.default.removeObserver)
        watching = nil
        guard let window else { return desk.hide(from: self) }
        desk.add(canvas)
        watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        look()
    }
    /// Hidden, covered or minimized: nothing is measured or drawn.
    private func look() { if window?.occlusionState.contains(.visible) == true { desk.show(in: self) } else { desk.hide(from: self) } }
    func close() {
        watching.map(NotificationCenter.default.removeObserver)
        watching = nil
        desk.hide(from: self)
    }

    // MARK: Words

    private static func write(_ size: Double, _ weight: NSFont.Weight, _ light: Double, _ align: CATextLayerAlignmentMode) -> CATextLayer {
        let text = CATextLayer()
        text.font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        (text.fontSize, text.alignmentMode) = (size, align)
        text.foregroundColor = NSColor.white.withAlphaComponent(light).cgColor
        text.contentsScale = 2
        text.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(), "opacity": NSNull(), "foregroundColor": NSNull()]
        return text
    }
    private static let pitches: [(Double, String)] = [(20, "20"), (50, "50"), (100, "100"), (200, "200"), (500, "500"), (1000, "1k"), (2000, "2k"), (5000, "5k"), (10000, "10k"), (20000, "20k")]
    private static let gains: [(Double, String)] = [(12, "+12"), (6, "+6"), (0, "0"), (-6, "−6"), (-12, "−12")]
    private static let levels: [(Double, String)] = [(-12, "−12 dBFS"), (-24, "−24 dBFS"), (-36, "−36 dBFS"), (-48, "−48 dBFS")]

    private func setUpWords() {
        layer?.addSublayer(words)
        words.zPosition = 1
        func add(_ string: String, _ text: CATextLayer) { text.string = string; axis.append(text); words.addSublayer(text) }
        for (_, name) in Self.pitches { add(name, Self.write(11, .medium, 0.62, .center)) }
        for (_, name) in Self.gains { add(name, Self.write(11, .medium, 0.62, .right)) }
        for (_, name) in Self.levels { add(name, Self.write(10, .medium, 0.38, .right)) }
        add("dB", Self.write(11, .medium, 0.62, .left))
        add("Hz", Self.write(11, .medium, 0.62, .right))
        for band in 0..<Equalizer.bandCount {
            let top = Self.write(10, .medium, 0.62, .center), dot = Self.write(11, .bold, 1, .center)
            (top.string, dot.string) = ("\(band + 1)", "\(band + 1)")
            bandNumbers.append(top)
            dotNumbers.append(dot)
            words.addSublayer(top)
            words.addSublayer(dot)
        }
        note.backgroundColor = CGColor(srgbRed: 0x1E / 255, green: 0x20 / 255, blue: 0x26 / 255, alpha: 1)
        (note.cornerRadius, note.cornerCurve, note.borderWidth, note.isHidden, note.zPosition) = (DS.Radius.row, .continuous, 1, true, 2)
        (note.shadowOpacity, note.shadowRadius, note.shadowOffset) = (0.55, 20, CGSize(width: 0, height: 18))
        note.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "borderColor": NSNull()]
        noteLine.font = NSFont.monospacedSystemFont(ofSize: 15, weight: .semibold)
        noteDetail.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        (noteLine.fontSize, noteDetail.fontSize) = (15, 12)
        noteLine.foregroundColor = .white
        noteDetail.foregroundColor = NSColor.white.withAlphaComponent(0.62).cgColor
        for text in [noteLine, noteDetail] { text.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]; note.addSublayer(text) }
        words.addSublayer(note)
    }

    private func placeAxis() {
        var place = axis.startIndex
        func put(_ frame: CGRect) { axis[place].frame = frame; place += 1 }
        for (hertz, _) in Self.pitches { put(CGRect(x: min(max(map.x(hertz), map.left + 8), map.right - 12) - 20, y: map.bottom + 10, width: 40, height: 14)) }
        for (gain, _) in Self.gains { put(CGRect(x: 0, y: map.y(gain) - 7, width: map.left - 8, height: 14)) }
        for (level, _) in Self.levels { put(CGRect(x: map.right - 74, y: map.floor(level) - 13, width: 70, height: 13)) }
        levelFrames = levels.map { let width = $0.preferredFrameSize().width.rounded(.up); return CGRect(x: $0.frame.maxX - width, y: $0.frame.minY, width: width, height: $0.frame.height) }
        put(CGRect(x: map.left + 6, y: map.top + 2, width: 24, height: 14))
        put(CGRect(x: map.right - 30, y: map.top + 2, width: 24, height: 14))
    }

    /// Where the words for the levels of the spectrum really stand.
    private var levelFrames: [CGRect] = []

    private func write(_ look: EqualizerLook, _ light: Double) {
        let now = Written(number: desk.designNumber, look: look, held: desk.held, selected: desk.selected, equalizer: desk.control.equalizer, isLocked: desk.isLocked, map: map)
        guard now != written else { return }
        written = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let equalizer = desk.control.equalizer
        for band in desk.bands.indices {
            let x = map.x(desk.bands[band].frequency), top = bandNumbers[band], dot = dotNumbers[band]
            // The tag of the dot in hand stands there.
            top.opacity = desk.held?.band == band ? 0 : look.numbers * Float(desk.isLocked ? 0.3 : 1)
            top.frame = CGRect(x: x - 10, y: map.top + 2, width: 20, height: 13)
            // A band with solo shows it in its dot, in both styles.
            let isSolo = equalizer.solo.contains(band), isInverted = look.isMono && desk.selected == band
            let word = isSolo ? "S" : "\(band + 1)"
            if dot.string as? String != word { dot.string = word }
            dot.opacity = isSolo ? 1 : look.numbers
            dot.foregroundColor = isInverted ? .white : .black
            dot.frame = CGRect(x: x - 10, y: map.yInside(desk.height(of: band)) - 7, width: 20, height: 14)
        }
        // A dot goes before a word.
        let dots = desk.bands.indices.map { CGPoint(x: map.x(desk.bands[$0].frequency), y: map.yInside(desk.height(of: $0))) }
        for text in levels { text.opacity = dots.contains { text.frame.insetBy(dx: -4, dy: -10).contains($0) } ? 0 : 1 }
        guard let held = desk.held else { note.isHidden = true; return }
        let band = equalizer.bands[held.band]
        let first = EqualizerDesk.hertz(band.frequency) + " · " + (band.kind.isCut ? "\(band.slope.rawValue) dB/oct" : EqualizerDesk.signed(band.gain) + " dB")
        let second = band.kind.title + " · width " + String(format: "%.2f", desk.width(of: held.band)) + " oct"
        if noteLine.string as? String != first { noteLine.string = first }
        if noteDetail.string as? String != second { noteDetail.string = second }
        let (one, two) = (noteLine.preferredFrameSize(), noteDetail.preferredFrameSize())
        let size = CGSize(width: max(one.width, two.width).rounded(.up) + 24, height: 54)
        let x = min(max(map.x(desk.bands[held.band].frequency), size.width / 2 + 8), bounds.width - size.width / 2 - 8), y = map.yInside(desk.height(of: held.band))
        note.frame = CGRect(x: x - size.width / 2, y: y - 22 - size.height < 8 ? y + 24 : y - 22 - size.height, width: size.width, height: size.height)
        noteLine.frame = CGRect(x: 12, y: 8, width: size.width - 24, height: 19)
        noteDetail.frame = CGRect(x: 12, y: 30, width: size.width - 24, height: 16)
        note.borderColor = look.isMono ? NSColor.white.withAlphaComponent(0.8).cgColor : NSColor(look.mark(held.band)).withAlphaComponent(0.8).cgColor
        note.isHidden = false
    }

    // MARK: Shapes

    /// How much of a pitch belongs to which two neighbors: half and half where their ranges meet.
    static func owners(_ pitch: Double, _ dots: [Double]) -> (band: Int, next: Int, share: Float) {
        guard let next = dots.firstIndex(where: { $0 > pitch }) else { return (dots.count - 1, dots.count - 1, 0) }
        guard next > 0 else { return (0, 0, 0) }
        let t = Float((pitch - dots[next - 1]) / max(dots[next] - dots[next - 1], 1e-9))
        return (next - 1, next, t * t * (3 - 2 * t))
    }

    private func paint(_ pen: inout EqualizerPen, _ size: CGSize) {
        let map = map, look = desk.look, scope = desk.scope, equalizer = desk.control.equalizer
        let light = desk.isLocked ? 0.3 : 1.0, dim = (equalizer.isOn ? 1 : 0.38) * light
        let (left, right, top, bottom) = (map.left, map.right, map.top, map.bottom)
        // The grid, on whole points so that its lines are sharp.
        for step in -4...4 {
            let gain = Double(step * 3)
            pen.box(left, map.y(gain).rounded(), right - left, 1, EqualizerPen.white(Float(light) * (step == 0 ? 0.24 : step % 2 == 0 ? 0.1 : 0.045)))
        }
        for decade in [10.0, 100, 1000, 10000] {
            for step in 1...9 {
                let hertz = decade * Double(step)
                guard Equalizer.frequencies.contains(hertz) else { continue }
                pen.box(map.x(hertz).rounded(), top, 1, bottom - top, EqualizerPen.white(Float(light) * (step == 1 ? 0.12 : step == 2 || step == 5 ? 0.07 : 0.035)))
            }
        }
        if look.numbers > 0 {
            for edge in zip(desk.bands, desk.bands.dropFirst()).map({ ($0.frequency * $1.frequency).squareRoot() }) {
                let x = map.x(edge).rounded()
                for y in stride(from: top + 18, to: bottom, by: 5) { pen.box(x, y, 1, 2, EqualizerPen.white(0.2 * look.numbers * Float(light))) }
            }
        }
        let dots = desk.bands.map { log2($0.frequency) }, spokenOf = desk.spokenOf
        if !desk.isLocked { paintSound(&pen, map, look, scope, dots, spokenOf) }

        // The levels at the right can be read over any bar.
        if !desk.isLocked { for frame in levelFrames { pen.box(frame.minX - 4, frame.minY - 1, frame.width + 8, frame.height + 2, radius: 4, EqualizerPen.gray(0)) } }

        // The curve goes exactly through the middle of every dot. Worked out only when it moves.
        if curve.number != desk.designNumber || curve.map != map {
            let count = max(2, Int((right - left) / 3)), pitches = (0..<count).map { left + (right - left) * Double($0) / Double(count - 1) }
            curve = (desk.designNumber, map, pitches, desk.design.curve(at: pitches.map(map.frequency)))
        }
        let (pitches, heights) = (curve.pitches, curve.heights)
        let zero = map.y(0)
        for (at, (x, gain)) in zip(pitches, heights).enumerated() where at > 0 {
            let y = (map.yInside(gain) + map.yInside(heights[at - 1])) / 2
            pen.box(pitches[at - 1], min(y, zero), x - pitches[at - 1], abs(y - zero), EqualizerPen.white(0.07 * Float(light) * (equalizer.isOn ? 1 : 0.4)))
        }
        let line = zip(pitches, heights).map { SIMD2(Float($0), Float(map.yInside($1))) }
        pen.line(line, 6, EqualizerPen.gray(0))
        pen.line(line, 2.5, EqualizerPen.gray(Float(dim)))

        for band in desk.bands.indices where band != spokenOf { paintDot(&pen, band, map, look, equalizer, dim, isSpokenOf: false) }
        if let spokenOf { paintDot(&pen, spokenOf, map, look, equalizer, dim, isSpokenOf: !desk.isLocked) }
        write(look, light)
    }

    private func paintSound(_ pen: inout EqualizerPen, _ map: PlotMap, _ look: EqualizerLook, _ scope: EqualizerScope, _ dots: [Double], _ spokenOf: Int?) {
        let step = log2(1000) / Double(scope.columns), bottom = map.bottom
        for column in scope.after.indices {
            let meter = scope.after[column], x = map.left + Double(column) * EQSize.pitch
            guard meter.level > Float(EQSize.floor) || meter.peak > Float(EQSize.floor) else { continue }
            let (band, next, share) = Self.owners(log2(20) + (Double(column) + 0.5) * step, dots)
            let color = look.marks[band] * (1 - share) + look.marks[next] * share
            let isOwn = spokenOf.map { (band == $0 && share <= 0.5) || (next == $0 && share > 0.5) }
            let bright = isOwn == nil ? look.bars : isOwn == true ? max(look.bars, look.numbers) : look.otherBars
            let y = map.floor(Double(meter.level))
            pen.box(x, y, EQSize.bar, bottom - y, EqualizerPen.solid(color, bright))
            pen.box(x, map.floor(Double(meter.peak)) - 2, EQSize.bar, EQSize.cap, EqualizerPen.gray(look.caps))
        }
        guard scope.before.contains(where: { $0.level > Float(EQSize.floor) }) else { return }
        let line = scope.before.enumerated().map { SIMD2(Float(map.left + Double($0) * EQSize.pitch + EQSize.bar / 2), Float(map.floor(Double($1.level)))) }
        if look.isMono { dashes(line) { pen.line($0, 1, EqualizerPen.gray(look.before)) } } else { pen.line(line, 1, EqualizerPen.gray(look.before)) }
    }

    /// 4 points of line, 3 of nothing.
    private func dashes(_ line: [SIMD2<Float>], _ draw: ([SIMD2<Float>]) -> Void) {
        var way: Float = 0
        for (from, to) in zip(line, line.dropFirst()) {
            let step = to - from, length = (step.x * step.x + step.y * step.y).squareRoot()
            guard length > 0 else { continue }
            var at: Float = 0
            while at < length {
                let phase = (way + at).truncatingRemainder(dividingBy: 7), isLine = phase < 4
                let rest = max(0.01, min((isLine ? 4 : 7) - phase, length - at))
                if isLine { draw([from + step * (at / length), from + step * ((at + rest) / length)]) }
                at += rest
            }
            way += length
        }
    }

    private func paintDot(_ pen: inout EqualizerPen, _ band: Int, _ map: PlotMap, _ look: EqualizerLook, _ equalizer: Equalizer, _ dim: Double, isSpokenOf: Bool) {
        let isHeld = desk.held?.band == band, isHovered = desk.hovered?.band == band && !desk.isLocked
        let x = map.x(desk.bands[band].frequency), y = map.yInside(desk.height(of: band))
        if isSpokenOf {
            for (grip, place) in bars(of: band) {
                let isLit = desk.held == .init(band: band, grip: grip) || desk.hovered == .init(band: band, grip: grip)
                let strength = desk.nudge(of: .width(band)), grown = desk.isStill ? 1 : 1 + (Nudge.size - 1) * strength
                let wide = (EQSize.widthBar.width + (isLit ? 2 : 0)) * grown, tall = EQSize.widthBar.height * grown
                pen.box(place.x - wide / 2 - 2.5, place.y - tall / 2 - 3, wide + 5, tall + 6, radius: 5, EqualizerPen.gray(0))
                pen.box(place.x - wide / 2, place.y - tall / 2, wide, tall, radius: wide / 2, desk.isStill && strength > 0 ? EqualizerPen.lit(look.marks[band], strength) : EqualizerPen.solid(look.marks[band], isLit ? 1 : 0.75))
            }
        }
        let strength = desk.nudge(of: .dot(band)), grown = desk.isStill ? 1 : 1 + (Nudge.size - 1) * strength
        let size = ((isHeld ? EQSize.dotHeld : isHovered ? EQSize.dotHovered : EQSize.dot) + look.dotGrowth) * grown
        let isQuiet = equalizer.muted.contains(band) || !equalizer.bands[band].isOn
        // 40 % of the light, which is 0.66 of a color's number. 0.4 of the number would look like a hole.
        let color = desk.isStill && strength > 0 ? EqualizerPen.lit(look.marks[band], strength) : EqualizerPen.solid(look.marks[band], Float(dim * (!isQuiet ? 1 : look.isMono ? 0.4 : 0.66)))
        pen.dot(x, y, size + EQSize.dotRing, EqualizerPen.gray(0))
        if look.isMono, desk.selected == band { pen.dot(x, y, size, stroke: 2, color) } else { pen.dot(x, y, size, color) }
        if desk.isKeyed, desk.selected == band, !desk.isLocked { pen.dot(x, y, size + 6, stroke: 2, EqualizerPen.gray(1)) }
    }

    /// Where the two width bars of a band stand, on the curve.
    private func bars(of band: Int) -> [(EqualizerDesk.Grip, CGPoint)] {
        guard !desk.bands[band].kind.isCut else { return [] }
        return [(EqualizerDesk.Grip.low, -1.0), (.high, 1)].compactMap { grip, side in
            let hertz = desk.bands[band].frequency * exp2(side * desk.design.widths[band])
            guard Equalizer.frequencies.contains(hertz) else { return nil }
            return (grip, CGPoint(x: map.x(hertz), y: map.yInside(desk.design.curve(at: [hertz])[0])))
        }
    }

    // MARK: Mouse, trackpad and finger

    private func hit(_ point: CGPoint) -> EqualizerDesk.Hold? {
        guard !desk.isLocked else { return nil }
        let near = desk.bands.indices.map { ($0, hypot(point.x - map.x(desk.bands[$0].frequency), point.y - map.yInside(desk.height(of: $0)))) }.min { $0.1 < $1.1 }!
        // A bar close to its dot can still be reached from its far side.
        if near.1 > EQSize.dotHovered {
            for band in [desk.hovered?.band, desk.isKeyed ? desk.selected : nil].compactMap({ $0 }) {
                for (grip, place) in bars(of: band) where abs(point.x - place.x) < 12 && abs(point.y - place.y) < 24 && abs(point.x - place.x) < near.1 { return .init(band: band, grip: grip) }
            }
        }
        return near.1 < EQSize.reach ? .init(band: near.0, grip: .dot) : nil
    }
    private func place(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hover(place(event)) }
    override func mouseExited(with event: NSEvent) { guard desk.held == nil else { return }; desk.hovered = nil; NSCursor.arrow.set() }
    private func hover(_ point: CGPoint) {
        guard desk.held == nil else { return }
        desk.hovered = bounds.contains(point) ? hit(point) : nil
        switch desk.hovered?.grip { case nil: NSCursor.arrow.set(); case .dot: NSCursor.openHand.set(); default: NSCursor.resizeLeftRight.set() }
    }

    override func mouseDown(with event: NSEvent) {
        let point = place(event)
        window?.makeFirstResponder(self)
        desk.isKeyed = false
        guard let hold = hit(point) else { return }
        if event.clickCount == 2, hold.grip == .dot {
            desk.selected = hold.band
            return desk.change(feels: true) { $0.move(hold.band, to: $0.bands[hold.band].frequency, gain: 0) }
        }
        let band = desk.control.equalizer.bands[hold.band]
        desk.take(hold)
        // The dot stays under the same place of the finger.
        let at = hold.grip == .dot ? CGPoint(x: map.x(band.frequency), y: map.y(band.gain)) : bars(of: hold.band).first { $0.0 == hold.grip }?.1 ?? point
        grab = (point, point, at.x, at.y, false)
        (hold.grip == .dot ? NSCursor.closedHand : .resizeLeftRight).set()
        speak()
    }
    override func mouseDragged(with event: NSEvent) {
        guard var grab, let held = desk.held else { return }
        let point = place(event), slow = event.modifierFlags.contains(.option) ? 0.25 : 1
        // A click that trembles is no drag.
        if !grab.moved, hypot(point.x - grab.start.x, point.y - grab.start.y) < 2 { return }
        grab.x += (point.x - grab.last.x) * slow
        grab.y += (point.y - grab.last.y) * slow
        (grab.last, grab.moved) = (point, true)
        self.grab = grab
        if held.grip == .dot { desk.pull(to: map.frequency(grab.x), gain: map.gain(grab.y)) } else { desk.widen(to: map.frequency(grab.x)) }
    }
    override func mouseUp(with event: NSEvent) {
        desk.letGo(settles: grab?.moved == true)
        grab = nil
        hover(place(event))
        speak()
    }
    override func scrollWheel(with event: NSEvent) {
        // Sideways is the way back out of the page.
        guard desk.held == nil, abs(event.scrollingDeltaX) <= abs(event.scrollingDeltaY), let hold = hit(place(event)) else { return super.scrollWheel(with: event) }
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.006 : 0.08)
        guard step != 0 else { return }
        desk.scaleWidth(hold.band, by: exp(step))
    }
    override func magnify(with event: NSEvent) {
        guard desk.held == nil, let hold = hit(place(event)) ?? desk.hovered else { return super.magnify(with: event) }
        desk.scaleWidth(hold.band, by: max(0.5, 1 + event.magnification))
    }

    // MARK: Keys

    override func becomeFirstResponder() -> Bool { desk.isKeyed = NSApp.currentEvent?.type == .keyDown; return true }
    override func resignFirstResponder() -> Bool { desk.isKeyed = false; return true }
    func takes(_ event: NSEvent) -> Bool {
        !desk.isLocked && event.modifierFlags.isDisjoint(with: [.command, .control, .option]) && ([123, 124, 125, 126].contains(event.keyCode) || ["-", "+", "=", "_", "0"].contains(event.charactersIgnoringModifiers))
    }
    override func keyDown(with event: NSEvent) {
        guard takes(event), !desk.isLocked else { return super.keyDown(with: event) }
        desk.isKeyed = true
        let band = desk.selected, shifts = event.modifierFlags.contains(.shift)
        func gain(_ step: Double) { desk.nudge { $0.move(band, to: $0.bands[band].frequency, gain: $0.bands[band].gain + step) } }
        func pitch(_ factor: Double) { desk.nudge { $0.move(band, to: $0.bands[band].frequency * factor, gain: $0.bands[band].gain) } }
        switch event.keyCode {
        case 123: if shifts { pitch(1 / 1.06) } else { desk.selected = (band + Equalizer.bandCount - 1) % Equalizer.bandCount }
        case 124: if shifts { pitch(1.06) } else { desk.selected = (band + 1) % Equalizer.bandCount }
        case 125: gain(-0.5)
        case 126: gain(0.5)
        default:
            switch event.charactersIgnoringModifiers {
            case "-", "_": desk.scaleWidth(band, by: 1 / 1.1)
            case "0": desk.change(feels: true) { $0.move(band, to: $0.bands[band].frequency, gain: 0) }
            default: desk.scaleWidth(band, by: 1.1)
            }
        }
        speak()
    }

    // MARK: VoiceOver

    private func speak() { NSAccessibility.post(element: self, notification: .valueChanged) }
    override func accessibilityValue() -> Any? {
        let band = desk.control.equalizer.bands[desk.selected]
        return "Band \(desk.selected + 1), \(band.kind.title), \(EqualizerDesk.hertz(band.frequency))" + (band.kind.isCut ? "" : ", \(EqualizerDesk.signed(band.gain)) decibels")
    }
    override func accessibilityPerformIncrement() -> Bool { step(0.5) }
    override func accessibilityPerformDecrement() -> Bool { step(-0.5) }
    private func step(_ gain: Double) -> Bool {
        let band = desk.selected
        desk.nudge { $0.move(band, to: $0.bands[band].frequency, gain: $0.bands[band].gain + gain) }
        return !desk.isLocked
    }
}

/// A view that answers some keys itself, before they become shortcuts of the app.
@MainActor protocol TakesKeys: NSView { func takes(_ event: NSEvent) -> Bool }
