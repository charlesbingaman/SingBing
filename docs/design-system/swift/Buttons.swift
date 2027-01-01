// SingBing buttons: the Outline style. One Ring per view at most.
import SwiftUI

/// Primary action: clear fill, 3 pt accent ring, accent label, soft glow.
struct RingButtonStyle: ButtonStyle {
    var radius: CGFloat? = nil          // nil = pill
    @Environment(\.scheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        let r = radius ?? 999
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        let tint = enabled ? scheme.accent : Theme.inkOff
        configuration.label
            .font(Theme.TypeStyle.control)
            .foregroundStyle(tint)
            .padding(.horizontal, 18).frame(minWidth: Theme.Space.touchMin, minHeight: Theme.Space.touchMin)
            .background(scheme.accent.opacity(configuration.isPressed ? 0.18 : (hovering ? 0.10 : 0)), in: shape)
            .overlay(shape.strokeBorder(tint, lineWidth: Theme.Size.ringStroke))
            .shadow(color: enabled ? scheme.accent.opacity(0.55) : .clear, radius: 14)
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? Theme.Motion.pressScale : 1)
            .animation(configuration.isPressed ? Theme.Motion.press : Theme.Motion.release, value: configuration.isPressed)
            .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }
}

/// Secondary: soft white fill.
struct TonalButtonStyle: ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        let fill = !enabled ? Theme.fill1 : (selected || hovering ? Theme.fillSelected : Theme.fill2)
        configuration.label
            .font(Theme.TypeStyle.control)
            .foregroundStyle(enabled ? Theme.ink : Theme.inkOff)
            .padding(.horizontal, 18).frame(minWidth: Theme.Space.touchMin, minHeight: Theme.Space.touchMin)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? Theme.Motion.pressScale : 1)
            .animation(configuration.isPressed ? Theme.Motion.press : Theme.Motion.release, value: configuration.isPressed)
            .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }
}

/// Quiet: symbol or label only. Previous, next, icons, tabs.
struct QuietButtonStyle: ButtonStyle {
    var radius: CGFloat = Theme.Radius.key
    var size: CGSize? = nil
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .foregroundStyle(enabled ? Theme.ink : Theme.inkOff)
            .frame(width: size?.width, height: size?.height)
            .frame(minWidth: Theme.Space.touchMin, minHeight: Theme.Space.touchMin)
            .background(configuration.isPressed ? Theme.fill2 : (hovering ? Theme.fill1 : .clear), in: shape)
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? Theme.Motion.pressScale : 1)
            .animation(configuration.isPressed ? Theme.Motion.press : Theme.Motion.release, value: configuration.isPressed)
            .onHover { h in withAnimation(Theme.Motion.hover) { hovering = h } }
    }
}

extension ButtonStyle where Self == RingButtonStyle { static var ring: RingButtonStyle { .init() } }
extension ButtonStyle where Self == TonalButtonStyle { static var tonal: TonalButtonStyle { .init() } }
extension ButtonStyle where Self == QuietButtonStyle { static var quiet: QuietButtonStyle { .init() } }

/// Previous, pause or play (Ring), next. Row in a horizontal strip, column in a side strip.
struct TransportKeys: View {
    var isPlaying: Bool
    var vertical = false
    var onPrevious: () -> Void, onPlayPause: () -> Void, onNext: () -> Void
    var body: some View {
        let S = Theme.Size.self
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            Button(action: onPrevious) { glyph("backward.end.fill") }
                .buttonStyle(QuietButtonStyle(size: CGSize(width: S.keyWidth, height: S.keyHeight)))
                .keyboardShortcut(.leftArrow, modifiers: .command).accessibilityLabel("Previous")
            Button(action: onPlayPause) {
                glyph(isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: vertical ? S.keyWidth - 36 : S.keyPlayWidth - 36, height: vertical ? 110 : S.keyHeight)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(RingButtonStyle(radius: Theme.Radius.key))
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Button(action: onNext) { glyph("forward.end.fill") }
                .buttonStyle(QuietButtonStyle(size: CGSize(width: S.keyWidth, height: S.keyHeight)))
                .keyboardShortcut(.rightArrow, modifiers: .command).accessibilityLabel("Next")
        }
    }
    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: Theme.Size.keyGlyph, weight: .semibold)).symbolRenderingMode(.monochrome)
    }
}
