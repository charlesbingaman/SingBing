import Playback
import SwiftUI

/// The presets side by side. Those that somebody saved have a menu of their own, for a right click or a resting finger.
struct PresetBar: View {
    private static let height = 30.0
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
                    segment.popMenu(isRow: false, light: .capsule) {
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
        Button(action: action) { Text(name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: Self.height) }
            .buttonStyle(SegmentStyle(isOn: isOn, bar: bar, reach: .reach(from: Self.height))).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
