import LivingColor
import SwiftUI

/// Whether the keyboard is on a slider. Then the arrow keys belong to it and not to the song.
@MainActor enum SliderFocus { static var isOn = false }

/// A value between two ends, moved in a straight line. The arrow keys go by 5 percent.
struct GlideSlider: View {
    /// Half the resting thumb: its middle is at `inset` + part × (width - 2 × `inset`).
    static let inset = 11.0
    /// For VoiceOver.
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Where the value goes when the thumb is let go.
    let snap: ((Double) -> Double)?
    /// Places that click, and whether its ends do.
    let stops: [Double]
    let hasEnds: Bool
    /// Something else moves it: the thumb is hollow until a hand takes it.
    let isLoose: Bool
    @Environment(\.scheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var isStill
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    /// How far beside the thumb's middle it was taken, while it is held.
    @State private var grip: Double?
    @State private var feel = Feel()
    @State private var nudges = 0
    /// How near to a stop is on it, in points.
    private static let reach = 3.0

    init(title: String, value: Binding<Double>, in range: ClosedRange<Double>, stops: [Double] = [], hasEnds: Bool = true, isLoose: Bool = false, snap: ((Double) -> Double)? = nil) {
        (self.title, _value, self.range, self.stops, self.hasEnds, self.isLoose, self.snap) = (title, value, range, stops, hasEnds, isLoose, snap)
    }

    var body: some View {
        let knob = grip != nil ? DS.Size.knobHeld : isHovered && isEnabled ? DS.Size.knobHovered : DS.Size.knob
        GeometryReader { space in
            let way = max(space.size.width - Self.inset * 2, 1), x = Self.inset + way * part
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(DS.Ink.fill).frame(height: DS.Size.track)
                Capsule(style: .circular).fill(scheme.accentColor.opacity(isLoose ? 0.38 : 1)).frame(width: x, height: DS.Size.track)
                ZStack {
                    Circle().fill(.white).shadow(color: .black.opacity(0.4), radius: 3, y: 2).opacity(isLoose ? 0 : 1)
                    Circle().strokeBorder(scheme.accentColor, lineWidth: 3).opacity(isLoose ? 1 : 0)
                }.frame(width: knob, height: knob).nudged(by: nudges)
                    .overlay { if isFocused, Keyboard.shared.isUsed { Circle().stroke(.white, lineWidth: 2).padding(-3) } }
                    .offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                // On the thumb it is taken where it is. Beside it, the thumb comes to the pointer.
                let off = grip ?? (abs(drag.startLocation.x - x) <= DS.Size.knobHeld / 2 ? drag.startLocation.x - x : 0)
                if grip == nil {
                    grip = off; feel.begin(notches(way), at: value)
                    // Taken without moving it is in the hand, too.
                    if isLoose { value = value }
                }
                set((drag.location.x - off - Self.inset) / way)
                if feel.move(to: value, title) { nudges += 1 }
            }.onEnded { _ in
                grip = nil
                if let snap { withAnimation(isStill ? nil : DS.Motion.release) { value = min(max(snap(value), range.lowerBound), range.upperBound) } }
            })
        }
        .frame(height: DS.Size.touch)
        .focusable(isEnabled).focused($isFocused).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) { press in
            Keyboard.shared.isUsed = true
            let old = value
            set(part + (press.key == .leftArrow || press.key == .downArrow ? -0.05 : 0.05))
            if feel.jump(notches(200), from: old, to: value, title) { nudges += 1 }
            return .handled
        }
        .onChange(of: isFocused) { _, isOn in SliderFocus.isOn = isOn }
        .onDisappear { if isFocused { SliderFocus.isOn = false } }
        .onHover { isHovered = $0 }
        .animation(isStill ? nil : DS.Motion.hover, value: knob)
        .opacity(isEnabled ? 1 : 0.38)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue("\(Int((part * 100).rounded())) percent")
        .accessibilityAdjustableAction { set(part + ($0 == .increment ? 0.05 : -0.05)) }
    }
    private var part: Double { (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound) }
    private func notches(_ way: Double) -> Notches { .slider(range, stops: stops, reach: Self.reach / way * (range.upperBound - range.lowerBound), hasEnds: hasEnds) }
    private func set(_ part: Double) {
        let new = range.lowerBound + min(max(part, 0), 1) * (range.upperBound - range.lowerBound)
        if new != value || isLoose { value = new }
    }
}
