import Playback
import SwiftUI

/// The presets side by side. Those that somebody saved have a menu of their own, for a right click or a resting finger.
struct PresetBar: View {
    private static let height = 30.0
    let control: EqualizerControl
    let rename: (EqualizerControl.Preset) -> Void
    let delete: (EqualizerControl.Preset) -> Void
    @State private var thumb = ThumbMover()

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
        }
        .padding(3).animation(DS.Motion.hover, value: chosen).slidingThumb(thumb, at: chosen).background(Capsule(style: .circular).fill(DS.Ink.fillFaint))
    }

    private func segment(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { thumb.go(to: Optional(name)); action() } label: { Text(name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: Self.height) }
            .buttonStyle(SegmentStyle(isOn: isOn, reach: .reach(from: Self.height))).thumbPlace(Optional(name)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
