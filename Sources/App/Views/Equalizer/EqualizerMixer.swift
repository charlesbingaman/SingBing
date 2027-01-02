import AppKit
import Playback
import SwiftUI

/// Where everything lies in the row of channels. The words and keys are SwiftUI's, what moves is drawn on one canvas above all nine.
struct MixerMap {
    /// How much height there is. Below full, mute and solo stand beside the fader instead of under it.
    enum Room {
        case full, low, tight
        var isLow: Bool { self != .full }
        var wave: Double { self == .tight ? 34 : 54 }
        var fader: Double { self == .tight ? 104 : 132 }
        /// The least height of the plot above it.
        var plot: Double { switch self { case .full: 360; case .low: 300; case .tight: 240 } }
        /// For the plot and the channels together.
        static func best(for height: Double) -> Room { [.full, .low].first { height >= $0.plot + MixerMap.height($0) } ?? .tight }
    }
    var width: Double
    var room: Room
    private var isLow: Bool { room.isLow }
    static let count = Equalizer.bandCount + 1, pad = 10.0
    var channel: Double { max(1, (width - EQSize.gap * Double(Self.count - 1)) / Double(Self.count)) }
    func x(_ place: Int) -> Double { Double(place) * (channel + EQSize.gap) }
    static func words(_ room: Room) -> Double { pad + room.wave + 8 }
    static func wordsHeight(_ isLow: Bool) -> Double { isLow ? EQSize.frequencyLine : EQSize.frequencyLine + 4 + EQSize.gainLine }
    static func faderTop(_ room: Room) -> Double { words(room) + wordsHeight(room.isLow) + 8 }
    static func height(_ room: Room) -> Double { faderTop(room) + room.fader + (room.isLow ? 0 : 8 + EQSize.key.height) + pad }
    /// The fader, the meter and, if they are beside them, the keys, as one group in the middle of the channel.
    private var group: Double { EQSize.faderWidth + 8 + EQSize.meter + (isLow ? 12 + EQSize.key.width : 0) }
    func fader(_ place: Int) -> CGRect { CGRect(origin: CGPoint(x: x(place) + (channel - group) / 2, y: Self.faderTop(room)), size: CGSize(width: EQSize.faderWidth, height: room.fader)) }
    func meter(_ place: Int) -> CGRect { let fader = fader(place); return CGRect(x: fader.maxX + 8, y: fader.minY, width: EQSize.meter, height: fader.height) }
    func wave(_ place: Int) -> CGRect { CGRect(x: x(place) + 8, y: Self.pad, width: max(1, channel - 16), height: room.wave) }
    /// The middle of the thumb, from the top of a fader of this height.
    static func thumb(_ gain: Double, _ height: Double) -> Double { EQSize.thumb.height / 2 + (0.5 - gain / 24) * (height - EQSize.thumb.height) }
    static func gain(_ y: Double, _ height: Double) -> Double { (0.5 - (y - EQSize.thumb.height / 2) / (height - EQSize.thumb.height)) * 24 }
}

struct EqualizerMixer: View {
    let desk: EqualizerDesk
    let room: MixerMap.Room

    var body: some View {
        let equalizer = desk.control.equalizer
        HStack(spacing: EQSize.gap) {
            ForEach(0..<MixerMap.count, id: \.self) { place in
                let isBand = place < EqualizerDesk.output
                Channel(desk: desk, place: place, room: room, name: isBand ? EqualizerDesk.hertz(equalizer.bands[place].frequency) : "OUT",
                        value: isBand && equalizer.bands[place].kind.isCut ? equalizer.bands[place].kind.title : EqualizerDesk.signed(desk.gain(place)) + " dB",
                        isMuted: equalizer.muted.contains(place), isSolo: equalizer.solo.contains(place))
            }
        }
        .overlay(MixerPicture(desk: desk, room: room).allowsHitTesting(false))
        .overlay { faders }
        .animation(DS.Motion.swap, value: desk.isMono)
    }

    private var faders: some View {
        GeometryReader { space in
            let map = MixerMap(width: space.size.width, room: room)
            ForEach(0..<MixerMap.count, id: \.self) { place in
                let frame = map.fader(place)
                Fader(desk: desk, place: place, gain: desk.gain(place), isOff: desk.isLocked || (place < EqualizerDesk.output && desk.control.equalizer.bands[place].kind.isCut))
                    .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                    .pointerStyle(.rowResize)
            }
        }
    }
}

/// One band's strip, or the output's. It gets its words as they are to be read, so that only the one in hand is made anew.
private struct Channel: View {
    let desk: EqualizerDesk
    let place: Int
    let room: MixerMap.Room
    let name: String, value: String
    let isMuted: Bool, isSolo: Bool
    private var isLow: Bool { room.isLow }
    private var isBand: Bool { place < EqualizerDesk.output }
    private var mark: Color { (desk.isMono ? EqualizerLook.mono : .color).mark(place) }

    var body: some View {
        let isSelected = desk.selected == place, isClipping = desk.isMono && desk.numbers.clipping.contains(place), light = desk.isLocked ? EQSize.locked : 1
        let words = isLow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
        VStack(spacing: 8) {
            Color.clear.frame(height: room.wave)
                .overlay(alignment: .topLeading) { if desk.isMono, isBand { Badge(number: place + 1, isInverted: isSelected) } }
                .padding(.horizontal, 3)
            words {
                Text(name).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(DS.Ink.primary).frame(height: EQSize.frequencyLine)
                    .overlay(alignment: .leading) { if !isLow, isClipping { ClipWord().fixedSize().offset(x: -46) } }
                Text(value).font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(DS.Ink.tertiary).frame(height: EQSize.gainLine)
                if isLow, isClipping { ClipWord().fixedSize() }
            }.lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 0) {
                Color.clear.frame(width: EQSize.faderWidth + 8 + EQSize.meter, height: room.fader)
                if isLow { keys(AnyLayout(VStackLayout(spacing: 8))).frame(width: EQSize.key.width).padding(.leading, 12) }
            }
            if !isLow { keys(AnyLayout(HStackLayout(spacing: 6))).frame(height: EQSize.key.height) }
        }
        .padding(.horizontal, 5).padding(.top, MixerMap.pad)
        .frame(maxWidth: .infinity).frame(height: MixerMap.height(room), alignment: .top).opacity(light)
        .background(.black, in: RoundedRectangle(EQSize.channel))
        .overlay(RoundedRectangle(EQSize.channel).strokeBorder(isSelected ? mark.opacity(light) : DS.Ink.line, lineWidth: isSelected ? 2 : 1).allowsHitTesting(false))
        .contentShape(RoundedRectangle(EQSize.channel))
        .simultaneousGesture(TapGesture().onEnded { if isBand { desk.selected = place } })
    }

    @ViewBuilder private func keys(_ layout: AnyLayout) -> some View {
        if isBand {
            layout {
                MixKey(letter: "M", name: "Mute band \(place + 1)", isOn: isMuted, mark: mark, isMono: desk.isMono) { desk.change { $0.muted.formSymmetricDifference([place]) } }
                MixKey(letter: "S", name: "Solo band \(place + 1)", isOn: isSolo, mark: mark, isMono: desk.isMono) { desk.change { $0.solo.formSymmetricDifference([place]) } }
            }
        } else { Text(isLow ? "" : "Output").labelStyle() }
    }
}

private struct Badge: View {
    let number: Int
    let isInverted: Bool
    var body: some View {
        Text("\(number)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(isInverted ? .black : .white)
            .frame(width: EQSize.badge, height: EQSize.badge).background(Circle().fill(.white.opacity(isInverted ? 1 : 0.14))).accessibilityHidden(true)
    }
}
/// The sound is too loud, said in words where there is no color for it.
struct ClipWord: View {
    var body: some View { Text("CLIP").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.black).padding(.horizontal, 5).padding(.vertical, 2).background(.white, in: RoundedRectangle(DS.Radius.item)) }
}

/// Mute or solo.
private struct MixKey: View {
    let letter: String, name: String
    let isOn: Bool
    let mark: Color
    let isMono: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        Button(action: action) { Text(letter).font(.system(size: 13, weight: .semibold, design: .monospaced)).frame(width: EQSize.key.width, height: EQSize.key.height) }
            .buttonStyle(Style(isOn: isOn, mark: mark, isMono: isMono)).tip(isEnabled ? name : "Not for Apple Music songs").accessibilityLabel(name).accessibilityAddTraits(.isToggle).accessibilityValue(isOn ? "On" : "Off")
    }
    private struct Style: ButtonStyle {
        let isOn: Bool, mark: Color, isMono: Bool
        func makeBody(configuration: Configuration) -> some View { Key(configuration: configuration, style: self) }
    }
    private struct Key: View {
        let configuration: ButtonStyleConfiguration
        let style: Style
        @State private var isHovered = false
        var body: some View {
            let isDown = configuration.isPressed, isFull = style.isOn && style.isMono
            let light = isFull ? (isDown ? 0.8 : isHovered ? 0.9 : 1) : style.isOn ? (isDown ? 0.34 : isHovered ? 0.3 : 0.26) : isDown ? 0.24 : isHovered ? 0.18 : 0.1
            configuration.label.foregroundStyle(isFull ? .black : style.isOn ? style.mark : DS.Ink.secondary)
                .background(RoundedRectangle(EQSize.keyRadius).fill(.white.opacity(light)))
                .scaleEffect(isDown ? 0.96 : 1).focusRing(AnyShape(RoundedRectangle(EQSize.keyRadius)))
                .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: light)
        }
    }
}

// MARK: What moves

private struct MixerPicture: NSViewRepresentable {
    let desk: EqualizerDesk
    let room: MixerMap.Room
    func makeNSView(context: Context) -> EqualizerCanvas {
        let canvas = EqualizerCanvas()
        canvas.onReady = { [weak desk] in desk?.wake() }
        desk.add(canvas)
        return canvas
    }
    func updateNSView(_ canvas: EqualizerCanvas, context: Context) {
        canvas.paint = { [weak desk, room] pen, size in if let desk { MixerPainter.paint(&pen, MixerMap(width: size.width, room: room), desk) } }
        desk.wake()
    }
}

@MainActor enum MixerPainter {
    /// What each segment of a meter needs to light, in dBFS. The last two are where clipping begins.
    static let steps: [Float] = [-54, -45, -38, -32, -27, -23, -19, -15, -12, -9, -6, -4.5, -3, -1]

    /// How long a band's picture is: about eight waves of its pitch, and never more than 20 ms.
    static func seconds(_ place: Int, _ equalizer: Equalizer) -> Double { place < Equalizer.bandCount ? min(0.02, max(0.001, 8 / equalizer.bands[place].frequency)) : 0.02 }

    static func paint(_ pen: inout EqualizerPen, _ map: MixerMap, _ desk: EqualizerDesk) {
        let equalizer = desk.control.equalizer, scope = desk.scope, look = desk.look
        for place in 0..<MixerMap.count {
            let isBand = place < EqualizerDesk.output, color = isBand ? look.marks[place] : look.out, isSelected = place == desk.selected
            let meter = isBand ? scope.bands[place] : scope.left.level > scope.right.level ? scope.left : scope.right
            let badge = isBand ? (EQSize.badge + 6) * Double(look.numbers) : 0, frame = map.wave(place)
            // The number of the band has its own place beside the wave.
            let wave = CGRect(x: frame.minX + badge, y: frame.minY, width: frame.width - badge, height: frame.height), middle = wave.midY
            pen.box(wave.minX, middle.rounded(), wave.width, 1, EqualizerPen.white(0.14))
            let isStrong = !isBand || isSelected, width = isStrong ? 1.6 : look.otherWaveWidth, ink = EqualizerPen.solid(color, isStrong ? 1 : look.otherWave)
            var isFlat = true
            if !desk.isLocked, meter.level > -60 {
                let samples = thin(scope.wave(place, seconds: seconds(place, equalizer)), to: wave.width * 2)
                // The shape is exact. Its height follows the level in dB, or quiet bands would be a flat line.
                let top = samples.reduce(0) { max($0, abs($1)) }
                if top > 1e-6, samples.count > 1 {
                    let level = min(max((20 * log10(top) + 60) / 60, 0), 1), scale = level * Float(wave.height) * 0.46 / top, step = Float(wave.width) / Float(samples.count - 1)
                    isFlat = false
                    pen.line(samples.enumerated().map { SIMD2(Float(wave.minX) + Float($0) * step, Float(middle) - $1 * scale) },
                             width, ink)
                }
            }
            // Silence is a flat line, not an empty place.
            if isFlat { pen.line([SIMD2(Float(wave.minX), Float(middle)), SIMD2(Float(wave.maxX), Float(middle))], width, ink) }
            paintFader(&pen, map.fader(place), isBand ? drawn(place, desk) : desk.shownLevel, isBand ? color : look.out, look, isOff: isBand && equalizer.bands[place].kind.isCut, nudge: desk.nudge(of: .fader(place)), isStill: desk.isStill)
            paintMeter(&pen, map.meter(place), desk.isLocked ? EqualizerScope.silence : meter.level, steps, color, look, isClipping: desk.isClipping(place), time: desk.time, isStill: desk.isStill)
        }
        if desk.isLocked { pen.dim(Float(EQSize.locked)) }
    }
    /// No more points than the screen has pixels. Of those that share one, the one furthest out stays.
    private static func thin(_ samples: [Float], to most: Double) -> [Float] {
        let share = Int(Double(samples.count) / max(most, 1))
        guard share > 1 else { return samples }
        return stride(from: 0, to: samples.count, by: share).map { start in
            var furthest = samples[start]
            for sample in samples[start..<min(start + share, samples.count)] where abs(sample) > abs(furthest) { furthest = sample }
            return furthest
        }
    }
    private static func drawn(_ band: Int, _ desk: EqualizerDesk) -> Double { min(max(desk.bands[band].gain, -12.5), 12.5) }

    private static func paintFader(_ pen: inout EqualizerPen, _ frame: CGRect, _ gain: Double, _ mark: SIMD3<Float>, _ look: EqualizerLook, isOff: Bool, nudge: Double, isStill: Bool) {
        pen.box(frame.midX - 3, frame.minY + 6, 6, frame.height - 12, radius: 3, EqualizerPen.white(0.14))
        pen.box(frame.minX + 8, frame.midY.rounded(), frame.width - 16, 1, EqualizerPen.white(0.3))
        guard !isOff else { return }
        let grown = isStill ? 1 : 1 + (Nudge.size - 1) * nudge, size = CGSize(width: EQSize.thumb.width * grown, height: EQSize.thumb.height * grown), y = frame.minY + MixerMap.thumb(gain, frame.height)
        pen.box(frame.midX - size.width / 2, y - size.height / 2, size.width, size.height, radius: 8, EqualizerPen.lit(EqualizerLook.color.out, isStill ? nudge : 0))
        pen.box(frame.midX - size.width / 2 + 6, y - 1, size.width - 12, 2, radius: 1, EqualizerPen.solid(look.isMono ? .zero : mark))
    }

    /// From the bottom up, one box for each step.
    static func paintMeter(_ pen: inout EqualizerPen, _ frame: CGRect, _ level: Float, _ steps: [Float], _ color: SIMD3<Float>, _ look: EqualizerLook, isClipping: Bool, time: Double, isStill: Bool) {
        let gap = 2.0, tall = (frame.height + gap) / Double(steps.count) - gap
        // Twice a second, as nothing may flash more than 3 times, and steady where motion is reduced.
        let isBright = isStill || Int(time * 4) % 2 == 0
        for (place, step) in steps.enumerated() {
            let y = frame.maxY - Double(place + 1) * (tall + gap) + gap, isTop = place >= steps.count - 2
            func box(_ color: SIMD4<Float>, stroke: Double = 0) { pen.box(frame.minX, y, frame.width, tall, radius: min(2, tall / 2), stroke: stroke, color) }
            if isTop, isClipping { box(look.isMono ? EqualizerPen.white(isBright ? 1 : 0.25) : EqualizerPen.solid(look.clip)) }
            else if level < step { box(EqualizerPen.white(0.12)) }
            else if step >= -3 { box(EqualizerPen.solid(look.near), stroke: look.isMono ? min(1, tall / 4) : 0) }
            else { box(EqualizerPen.solid(color)) }
        }
    }
}

// MARK: The fader's touch

private struct Fader: NSViewRepresentable {
    let desk: EqualizerDesk
    let place: Int
    let gain: Double
    let isOff: Bool
    func makeNSView(context: Context) -> FaderView { FaderView(desk, place) }
    func updateNSView(_ view: FaderView, context: Context) { view.show(gain, isOff) }
}

/// The part of a fader that is touched. What is seen of it is on the canvas.
private final class FaderView: NSView, TakesKeys {
    private let desk: EqualizerDesk
    private let place: Int
    private var isOff = false
    private var grab: (y: Double, gain: Double)?
    private var wheel = 0.0
    private let ring = CALayer()

    init(_ desk: EqualizerDesk, _ place: Int) {
        (self.desk, self.place) = (desk, place)
        super.init(frame: .zero)
        wantsLayer = true
        (ring.borderColor, ring.borderWidth, ring.cornerRadius, ring.cornerCurve, ring.isHidden) = (.white, 2, DS.Radius.row, .continuous, true)
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(place == EqualizerDesk.output ? "Output level" : "Band \(place + 1) level")
        setAccessibilityMinValue(-12)
        setAccessibilityMaxValue(12)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { !isOff }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds.insetBy(dx: -2, dy: -2)
        CATransaction.commit()
    }

    func show(_ gain: Double, _ isOff: Bool) {
        self.isOff = isOff
        setAccessibilityValue(EqualizerDesk.signed(gain) + " decibels")
        setAccessibilityEnabled(!isOff)
    }
    private func set(_ gain: Double) {
        let new = min(max((gain * 2).rounded() / 2, -12), 12)
        guard new != desk.gain(place) else { return }
        desk.nudge(fader: place) { [desk, place] in desk.setGain(place, new, in: &$0) }
    }

    override func mouseDown(with event: NSEvent) {
        guard !isOff else { return }
        window?.makeFirstResponder(self)
        ring.isHidden = true
        if place < EqualizerDesk.output { desk.selected = place }
        if event.clickCount == 2 { return set(0) }
        let y = convert(event.locationInWindow, from: nil).y, before = desk.gain(place)
        desk.giveBack = { [weak self] in self?.grab = nil; self?.set(before) }
        // Beside the thumb, it comes to the finger.
        if abs(y - MixerMap.thumb(desk.gain(place), bounds.height)) > EQSize.thumb.height / 2 + 2 { set(MixerMap.gain(y, bounds.height)) }
        grab = (y, desk.gain(place))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let way = convert(event.locationInWindow, from: nil).y - grab.y
        set(grab.gain - way * 24 / max(1, bounds.height - EQSize.thumb.height))
    }
    override func mouseUp(with event: NSEvent) { (grab, desk.giveBack) = (nil, nil) }
    override func scrollWheel(with event: NSEvent) {
        // Sideways is the way back out of the page.
        guard !isOff, abs(event.scrollingDeltaX) <= abs(event.scrollingDeltaY) else { return super.scrollWheel(with: event) }
        // Fingers up is louder, whichever way the Mac scrolls.
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)
        wheel += event.isDirectionInvertedFromDevice ? -step : step
        let notches = (wheel / 8).rounded(.towardZero)
        guard notches != 0 else { return }
        wheel -= notches * 8
        set(desk.gain(place) + notches * 0.5)
    }

    override func becomeFirstResponder() -> Bool { ring.isHidden = NSApp.currentEvent?.type != .keyDown; return true }
    override func resignFirstResponder() -> Bool { ring.isHidden = true; return true }
    func takes(_ event: NSEvent) -> Bool { !isOff && event.modifierFlags.isDisjoint(with: [.command, .control, .option]) && ([125, 126].contains(event.keyCode) || event.charactersIgnoringModifiers == "0") }
    override func keyDown(with event: NSEvent) {
        guard takes(event) else { return super.keyDown(with: event) }
        ring.isHidden = false
        set(event.keyCode == 126 ? desk.gain(place) + 0.5 : event.keyCode == 125 ? desk.gain(place) - 0.5 : 0)
    }
    override func accessibilityPerformIncrement() -> Bool { set(desk.gain(place) + 0.5); return !isOff }
    override func accessibilityPerformDecrement() -> Bool { set(desk.gain(place) - 0.5); return !isOff }
}
