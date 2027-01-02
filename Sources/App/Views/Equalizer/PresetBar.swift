import Playback
import SwiftUI

/// The presets side by side. Those that somebody saved have a menu of their own, for a right click or a resting finger.
struct PresetBar: View {
    let control: EqualizerControl
    let save: () -> Void
    let rename: (EqualizerControl.Preset) -> Void
    let delete: (EqualizerControl.Preset) -> Void
    @Namespace private var bar
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        let now = control.summary, chosen = now.preset
        HStack(spacing: 0) {
            ForEach(now.presets) { preset in
                let segment = segment(preset.name, isOn: preset.name == chosen) { control.use(preset) }
                if now.own.contains(preset.name) {
                    segment.popMenu(light: 15) {
                        PopItem("Rename…") { rename(preset) }
                        PopItem("Delete", isDestructive: true) { delete(preset) }
                    }
                } else { segment }
            }
            segment("Save as…", isOn: false, action: save)
        }
        .padding(3).background(Capsule(style: .circular).fill(DS.Ink.fillFaint))
        .animation(isStill ? DS.Motion.still : DS.Motion.move, value: chosen)
    }

    private func segment(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: 30) }
            .buttonStyle(Style(isOn: isOn, bar: bar)).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private struct Style: ButtonStyle {
        let isOn: Bool
        let bar: Namespace.ID
        func makeBody(configuration: Configuration) -> some View { Segment(configuration: configuration, isOn: isOn, bar: bar) }
    }
    private struct Segment: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool
        let bar: Namespace.ID
        @State private var isHovered = false
        var body: some View {
            let isDown = configuration.isPressed
            configuration.label.foregroundStyle(isOn || isHovered ? DS.Ink.primary : DS.Ink.secondary)
                .background {
                    if isOn { Capsule(style: .circular).fill(.white.opacity(DS.Light.of(isHovered: isHovered, isPressed: isDown, isSelected: true))).matchedGeometryEffect(id: "thumb", in: bar) }
                    else if isDown { Capsule(style: .circular).fill(.white.opacity(0.1)) }
                }
                .contentShape(Rectangle()).scaleEffect(isDown ? 0.96 : 1).focusRing(AnyShape(Capsule(style: .circular)))
                .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: isHovered).animation(DS.Motion.hover, value: isDown)
        }
    }
}
