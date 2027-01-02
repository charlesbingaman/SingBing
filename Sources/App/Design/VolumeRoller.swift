import AppKit
import LivingColor
import Playback
import SwiftUI

/// A ridged roller on its side. Swipe up or down on it, scroll over it, or drag it. A click mutes. Nothing is rotated.
struct VolumeRoller: View {
    let volume: Volume
    /// How far it goes for one swipe, from the settings.
    var travel = 1.0
    /// Where no number stands beside it, it shows one itself while it is turned.
    var showsNumber = false
    /// Smaller where it is narrow, because the corners need their room.
    var radius = DS.Radius.key
    let roll: (Double) -> Void
    let mute: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false
    @State private var isTurning = false
    @State private var nudges = 0

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let gap = 8.0, phase = -(volume.level * 200).truncatingRemainder(dividingBy: gap)
            var y = phase - gap
            while y < size.height + gap {
                // Ridges come closer together toward the edges, as on a round body.
                let t = (y / size.height - 0.5) * 2, bent = sin(max(-1, min(1, t)) * .pi / 2)
                let place = (bent / 2 + 0.5) * size.height, light = 1 - abs(bent)
                context.fill(Path(CGRect(x: 0, y: place, width: size.width, height: 1 + 2 * light)), with: .color(DS.Ink.ridge.opacity(0.35 + 0.65 * light)))
                y += gap
            }
        }
        .background(DS.Ink.groove)
        .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .clear, location: 0.32), .init(color: .white.opacity(0.14), location: 0.5),
                                        .init(color: .clear, location: 0.68), .init(color: .black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(radius))
        .overlay(RoundedRectangle(radius).strokeBorder(.white.opacity(contrast == .increased ? 0.9 : isHovered ? 0.6 : 0.22), lineWidth: isHovered ? 2 : 1.3))
        .brightness(isHovered ? 0.06 : 0)
        .nudged(by: nudges, grows: false)
        .onChange(of: volume.level) { _, new in if new <= 0 || new >= 1 { nudges += 1 } }
        .overlay(RollerTouch(level: volume.level, travel: travel, roll: roll, tap: mute))
        .opacity(volume.isMuted ? 0.55 : 1)
        .overlay { if showsNumber, isTurning { number.transition(.opacity) } }
        .onChange(of: volume) { if showsNumber { withAnimation(DS.Motion.hover) { isTurning = true } } }
        .task(id: Turn(volume: volume, isOn: isTurning)) {
            guard isTurning, (try? await Task.sleep(for: .seconds(DS.Motion.numberStay))) != nil else { return }
            withAnimation(DS.Motion.hoverOut) { isTurning = false }
        }
        .accessibilityElement().accessibilityLabel("Volume").accessibilityValue(volume.isMuted ? "Muted" : "\(volume.percent) percent")
        .accessibilityAdjustableAction { roll($0 == .increment ? 0.05 : -0.05) }
        .accessibilityAction { mute() }.accessibilityAction(named: volume.isMuted ? "Unmute" : "Mute") { mute() }
        .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: isHovered)
        .pointerStyle(.rowResize)
        .tip("Swipe up or down. Click to mute.")
    }

    private struct Turn: Equatable { var volume: Volume; var isOn: Bool }
    private var number: some View {
        Group { if volume.isMuted { Image(systemName: "speaker.slash.fill").font(DS.Font.strong) } else { Text("\(volume.percent)").font(DS.Font.strong).monospacedDigit() } }
            .foregroundStyle(DS.Ink.primary).frame(minWidth: 38, minHeight: 30)
            .background(DS.Ink.tip, in: RoundedRectangle(DS.Radius.item)).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Ten lamps that fill upward.
struct LevelLamps: View {
    let volume: Volume
    @Environment(\.scheme) private var scheme
    var body: some View {
        let lit = volume.isMuted ? 0 : Int((volume.level * 10).rounded(.up))
        VStack(spacing: 3.6) {
            ForEach((0..<10).reversed(), id: \.self) { i in
                Capsule().fill(i < lit ? scheme.accentColor : DS.Ink.lampOff).shadow(color: i < lit ? scheme.accentColor.opacity(0.8) : .clear, radius: 4)
            }
        }.frame(width: 9).accessibilityHidden(true)
    }
}

private struct RollerTouch: NSViewRepresentable {
    let level: Double, travel: Double
    let roll: (Double) -> Void
    let tap: () -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) { (pad.level, pad.travel, pad.roll, pad.tap) = (level, travel, roll, tap) }

    final class Pad: NSView {
        /// Where the volume is. Counted along, because several movements can come before it is drawn.
        var level = 0.0, travel = 1.0
        var roll: (Double) -> Void = { _ in }, tap: () -> Void = {}
        private let feel = Feel()
        /// Points for the whole way from silent to full.
        private let way = 200.0
        private var last = 0.0, moved = 0.0, speed = 0.0, time = 0.0
        private var coast: Task<Void, Never>?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        private func move(_ points: Double, isByHand: Bool? = nil) {
            let part = points / way * travel
            level = min(max(level + part, 0), 1)
            roll(part)
            feel.move(to: level, "volume", isByHand: isByHand)
        }
        override func mouseDown(with event: NSEvent) { coast?.cancel(); (last, moved, speed, time) = (event.locationInWindow.y, 0, 0, event.timestamp); feel.begin(.volume, at: level) }
        override func mouseDragged(with event: NSEvent) {
            let y = event.locationInWindow.y, step = y - last, passed = max(event.timestamp - time, 0.001)
            (last, time) = (y, event.timestamp)
            moved += abs(step)
            speed = speed * 0.6 + step / passed * 0.4
            move(step)
        }
        override func mouseUp(with event: NSEvent) {
            if moved < 4 { return tap() }
            guard event.timestamp - time < 0.06, abs(speed) > 250 else { return }
            // It has weight: a quick flick runs on a little.
            coast = Task { [weak self] in
                while let self, abs(self.speed) > 20, !Task.isCancelled {
                    self.move(self.speed * 0.016, isByHand: false)
                    self.speed *= 0.86
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }
        override func scrollWheel(with event: NSEvent) {
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
            if event.phase == .began { feel.begin(.volume, at: level) }
            // Fingers up is louder, whichever way the Mac scrolls.
            move(event.isDirectionInvertedFromDevice ? -step * 0.6 : step * 0.6)
        }
    }
}
