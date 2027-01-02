import AppKit
import LivingColor
import SwiftUI

/// How much of the singer is left. The only control on the page, moved in a straight line.
struct VoiceBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false
    @State private var isHeld = false
    /// Nobody has touched or moved anything for a while.
    @State private var saysReady = false
    @State private var wasLocked = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let stage = app.stage, isLocked = stage.isLocked, amount = stage.amount
        let isDim = app.stillness.isStill && !isHeld
        VStack(spacing: DS.Space.s) {
            HStack(spacing: DS.Space.n) {
                Text("VOICE").foregroundStyle(DS.Ink.tertiary)
                if let note = note(stage) { Text(note).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1).minimumScaleFactor(0.7).transition(.opacity) }
                if stage.shop.state == .failed { TryAgain() }
                Spacer(minLength: 0)
                Text(VoiceAmount.text(amount).uppercased()).foregroundStyle(isLocked ? DS.Ink.off : DS.Ink.primary).monospacedDigit()
            }
            .font(DS.Font.far).frame(minHeight: DS.Size.touch)
            GeometryReader { space in
                let knob = DS.Size.voiceKnob, edge = DS.Size.voiceEdge, way = max(space.size.width - knob - 2 * edge, 1), x = edge + way * amount
                ZStack(alignment: .leading) {
                    Capsule(style: .circular).fill(DS.Ink.fillFaint)
                    // On its way, it fills with what is done.
                    Capsule(style: .circular).fill(isLocked ? AnyShapeStyle(DS.Ink.fillFaint) : AnyShapeStyle(LinearGradient(colors: [scheme.field1Color, scheme.field2Color, scheme.accentColor], startPoint: .leading, endPoint: .trailing).opacity(0.55))).opacity(isLocked && stage.shop.state != .working ? 0 : 1)
                        .frame(width: isLocked ? max(DS.Size.voiceBar, space.size.width * stage.shop.progress) : x + knob + edge)
                    Circle().fill(.white.opacity(isLocked ? 0.38 : 1)).overlay { Circle().strokeBorder(isLocked ? Color.black.opacity(0.3) : scheme.accentColor, lineWidth: 3).padding(5) }
                        .frame(width: knob, height: knob).nudged(by: stage.nudges)
                        .scaleEffect(isHeld ? 1.1 : isHovered && !isLocked ? 1.04 : 1).offset(x: x)
                }
                .overlay { VoiceTouch(stage: stage, isLocked: isLocked, way: way) { isHeld = $0 } }
                .overlay { if isFocused, Keyboard.shared.isUsed { Capsule(style: .circular).strokeBorder(.white, lineWidth: 2).padding(-4).allowsHitTesting(false) } }
                .onHover { isHovered = $0 }
            }
            .frame(height: DS.Size.voiceBar)
            .focusable(!isLocked).focused($isFocused).focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) { press in
                Keyboard.shared.isUsed = true
                stage.stepAmount((press.key == .leftArrow || press.key == .downArrow ? -1 : 1) * (press.modifiers.contains(.shift) ? 0.01 : 0.05))
                return .handled
            }
            .onChange(of: isFocused) { _, isOn in SliderFocus.isOn = isOn }
            .onDisappear { if isFocused { SliderFocus.isOn = false } }
            .accessibilityElement().accessibilityLabel("Voice").accessibilityValue(amount <= 0 ? "gone" : "\(Int((amount * 100).rounded())) percent")
            .accessibilityAdjustableAction { if !isLocked { stage.stepAmount($0 == .increment ? 0.05 : -0.05) } }
            GeometryReader { space in
                let knob = DS.Size.voiceKnob, edge = DS.Size.voiceEdge, way = max(space.size.width - knob - 2 * edge, 1)
                ForEach(VoiceAmount.Stop.allCases, id: \.self) { stop in
                    Button { withAnimation(DS.Motion.calm(DS.Motion.carry)) { stage.jumpAmount(to: stop.rawValue) } } label: {
                        Text(stop.name).font(DS.Font.row).foregroundStyle(isLocked ? DS.Ink.off : amount == stop.rawValue ? DS.Ink.primary : DS.Ink.tertiary).frame(width: 76, height: DS.Size.touch)
                    }
                    .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular))))
                    .position(x: edge + knob / 2 + way * stop.rawValue, y: DS.Size.touch / 2)
                }
            }
            .frame(height: DS.Size.touch).disabled(isLocked)
        }
        .opacity(isDim ? 0.38 : 1).animation(isDim ? DS.Motion.fadeAway : DS.Motion.hover, value: isDim)
        .animation(DS.Motion.hover, value: isHovered).animation(DS.Motion.hover, value: isHeld).animation(DS.Motion.calm(), value: isLocked)
        .animation(DS.Motion.swap, value: note(stage)).animation(.easeInOut(duration: 0.6), value: scheme)
        .onAppear { wasLocked = isLocked }
        .task(id: isLocked) {
            defer { wasLocked = isLocked }
            guard !isLocked, wasLocked else { saysReady = false; return }
            saysReady = true
            try? await Task.sleep(for: .seconds(3))
            saysReady = false
        }
    }
    private func note(_ stage: SongStage) -> String? {
        switch stage.shop.state {
        case .idle: nil
        case .apple: "The voice can't be turned down on Apple Music songs. Songs on this Mac can."
        case .failed: "The voice could not be taken out of this song."
        case .tooLong: "The voice stays in songs over 30 minutes."
        case .missing: "This copy of SingBing came without the part that takes the voice out."
        case .working, .ready: !stage.shop.isAwake ? "Taking the voice out." : saysReady ? "Ready." : nil
        }
    }
}

/// The hand on the bar: a press anywhere brings the thumb there, a drag moves it, and two fingers or a wheel move it too.
private struct VoiceTouch: NSViewRepresentable {
    let stage: SongStage, isLocked: Bool, way: Double
    let hold: (Bool) -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) { (pad.stage, pad.isLocked, pad.way, pad.hold) = (stage, isLocked, way, hold) }

    final class Pad: NSView, TakesSwipes {
        weak var stage: SongStage?
        var isLocked = false, way = 1.0, hold: (Bool) -> Void = { _ in }
        private var grip = 0.0, raw = 0.0, scrolled = 0.0
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { false }
        private func part(_ event: NSEvent) -> Double { (convert(event.locationInWindow, from: nil).x - DS.Size.voiceEdge - DS.Size.voiceKnob / 2) / way }

        override func mouseDown(with event: NSEvent) {
            guard !isLocked, let stage else { return }
            // On the thumb it is taken where it is. Beside it, the thumb comes to the finger.
            let off = part(event) - stage.amount
            grip = abs(off) * way <= DS.Size.voiceKnob / 2 ? off : 0
            stage.takeVoice()
            hold(true)
            stage.setAmount(part(event) - grip)
        }
        override func mouseDragged(with event: NSEvent) { if !isLocked { stage?.setAmount(part(event) - grip) } }
        override func mouseUp(with event: NSEvent) { hold(false) }
        override func scrollWheel(with event: NSEvent) {
            guard !isLocked, let stage else { return }
            // A new movement begins where the thumb is. In between it is counted along, or it would never leave a stop.
            if event.phase == .began || event.phase == [] && event.momentumPhase == [] && event.timestamp - scrolled > 0.4 { raw = stage.amount; stage.takeVoice() }
            scrolled = event.timestamp
            let turn: Double = event.isDirectionInvertedFromDevice ? 1 : -1, step = event.hasPreciseScrollingDeltas ? 1.0 : 14
            let by = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX * turn : -event.scrollingDeltaY * turn
            raw = min(1, max(0, raw + by * step / way))
            stage.setAmount(raw)
        }
    }
}
