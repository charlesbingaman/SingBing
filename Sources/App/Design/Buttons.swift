import LivingColor
import SwiftUI

/// Every button sinks slightly and brightens under a press.
struct PressStyle: ButtonStyle {
    var depth = 0.96
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !isStill ? depth : 1)
            .brightness(configuration.isPressed ? 0.15 : 0)
            .opacity(isEnabled ? 1 : 0.38)
            
            .animation(isStill ? nil : configuration.isPressed ? DS.Motion.press : DS.Motion.release, value: configuration.isPressed)
    }
}

/// Back and next: the symbol alone. Play and pause: a thin lit ring around it.
struct OutlineKey: View {
    enum Kind { case previous, play, pause, next }
    let kind: Kind
    var isUpright = false
    /// Less room, in a small window.
    var isTight = false
    let action: () -> Void
    @Environment(\.scheme) private var scheme

    var body: some View {
        Button(action: action) {
            if isMain {
                KeySymbol(kind: kind).fill(scheme.accentColor).frame(width: 36, height: 36)
                    .frame(width: isUpright ? 86 : isTight ? 96 : 128, height: isUpright && !isTight ? 110 : 80)
                    .overlay(RoundedRectangle(DS.Radius.key).strokeBorder(scheme.accentColor, lineWidth: 3))
                    .background(RoundedRectangle(DS.Radius.key).fill(scheme.accentColor.opacity(0.05)).shadow(color: scheme.accentColor.opacity(0.55), radius: 16))
            } else {
                KeySymbol(kind: kind).fill(DS.Ink.primary).frame(width: 36, height: 36).frame(width: isTight && !isUpright ? 56 : 86, height: !isUpright ? 80 : isTight ? 48 : 66)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .help(name)
    }
    private var isMain: Bool { kind == .play || kind == .pause }
    private var name: String { switch kind { case .previous: "Previous"; case .play: "Play"; case .pause: "Pause"; case .next: "Next" } }
}

/// The rounded symbols of round three, on a 24 unit square.
struct KeySymbol: Shape {
    let kind: OutlineKey.Kind
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ round: Double) -> Path {
            var line = Path()
            line.move(to: a); line.addLine(to: b); line.addLine(to: c); line.closeSubpath()
            return line.union(line.strokedPath(StrokeStyle(lineWidth: round, lineJoin: .round)))
        }
        func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r) }
        let path: Path = switch kind {
        case .play: triangle(CGPoint(x: 8.5, y: 6), CGPoint(x: 8.5, y: 18), CGPoint(x: 18.5, y: 12), 3)
        case .pause: bar(5.5, 4.5, 4.6, 15, 1.8).union(bar(13.9, 4.5, 4.6, 15, 1.8))
        case .previous: bar(4.2, 5.5, 2.8, 13, 1.4).union(triangle(CGPoint(x: 18, y: 7.2), CGPoint(x: 18, y: 16.8), CGPoint(x: 10.6, y: 12), 2.6))
        case .next: bar(17, 5.5, 2.8, 13, 1.4).union(triangle(CGPoint(x: 6, y: 7.2), CGPoint(x: 6, y: 16.8), CGPoint(x: 13.4, y: 12), 2.6))
        }
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: unit, y: unit))
    }
}

/// Shuffle, repeat and stop-after: the symbol alone, like back and next. On, it is lit, with a small lamp
/// under it, or the word for a special kind, so that color is never the only sign.
struct ModeKey: View {
    /// What it is and how it stands, for the tooltip and VoiceOver.
    let name: String, value: String
    let symbol: String
    let isOn: Bool
    /// "Albums", if it isn't the ordinary kind.
    var kind: String?
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 23, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? scheme.accentColor : DS.Ink.primary)
                .shadow(color: isOn ? scheme.accentColor.opacity(0.55) : .clear, radius: 8)
                .frame(width: DS.Size.mode, height: 60)
                .overlay(alignment: .bottom) {
                    Group {
                        if let kind, isOn { Text(kind).font(DS.Font.tiny).textCase(.uppercase).fixedSize() } else { Circle().frame(width: 5, height: 5).opacity(isOn ? 1 : 0) }
                    }
                    .foregroundStyle(scheme.accentColor).frame(height: 12)
                }
        }
        .buttonStyle(PressStyle())
        .animation(DS.Motion.press, value: isOn)
        .help("\(name): \(value)")
        .accessibilityLabel(name).accessibilityValue(value).accessibilityAddTraits(.isToggle)
    }
}

/// On or off in a panel: a small lamp switch with its name.
struct LampSwitch: View {
    let name: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Capsule().fill(.black).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.lampOff, lineWidth: 1.2))
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(isOn ? scheme.accentColor : Color(white: 0.55)).padding(3.5)
                            .shadow(color: isOn ? scheme.accentColor : .clear, radius: 6)
                    }
                    .frame(width: 50, height: 26)
                Text(name).font(DS.Font.label).tracking(1).textCase(.uppercase).lineLimit(1).fixedSize()
            }
            .foregroundStyle(DS.Ink.primary)
            .frame(minHeight: DS.Size.touch, alignment: .leading)
        }
        .buttonStyle(PressStyle())
        .animation(DS.Motion.press, value: isOn)
        .accessibilityLabel(name).accessibilityValue(isOn ? "On" : "Off").accessibilityAddTraits(.isToggle)
    }
}

/// A glass capsule with a symbol, a text or both.
struct PillButton: View {
    var title: String?
    var symbol: String?
    var isOn = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) }
                if let title { Text(title).lineLimit(1) }
            }
            .font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
            .padding(.horizontal, title == nil ? 0 : 18)
            .frame(minWidth: DS.Size.touch, minHeight: DS.Size.touch)
            .background(Capsule().fill(isOn ? DS.Ink.fillStrong : .clear))
        }
        .buttonStyle(PressStyle()).glassPill()
    }
}

/// Play, Shuffle and the like on a page. The first one is lit.
struct ActionButton: View {
    let title: String
    var isMain = false
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button(action: action) {
            Text(title).font(DS.Font.strong).lineLimit(1).fixedSize()
                .foregroundStyle(isMain ? scheme.accentColor : DS.Ink.primary)
                .padding(.horizontal, 20).frame(minHeight: DS.Size.touch)
                .background(Capsule().fill(isMain ? .clear : DS.Ink.fill))
                .overlay(Capsule(style: .circular).strokeBorder(isMain ? scheme.accentColor : .clear, lineWidth: 3))
        }.buttonStyle(PressStyle())
    }
}

/// One choice of a few, in a glass capsule.
struct SegmentBar<Value: Hashable>: View {
    let options: [(Value, String)]
    let selected: Value?
    var isGlass = true
    var isSmall = false
    let choose: (Value) -> Void
    var body: some View {
        let bar = HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                Button { choose(value) } label: {
                    Text(title).font(isSmall ? .system(size: 13, weight: .semibold) : DS.Font.strong).lineLimit(1).fixedSize()
                        .foregroundStyle(DS.Ink.primary.opacity(value == selected ? 1 : 0.78))
                        .padding(.horizontal, isSmall ? 11 : 18)
                        .frame(minHeight: isSmall ? 30 : DS.Size.touch - 6)
                        .background(Capsule().fill(value == selected ? DS.Ink.fillStrong : .clear))
                        .padding(.vertical, 3)
                }
                .buttonStyle(PressStyle(depth: 0.97))
                .accessibilityAddTraits(value == selected ? .isSelected : [])
            }
        }.padding(.horizontal, 3)
        if isGlass { bar.glassPill() } else { bar.background(Capsule().fill(.white.opacity(0.08))) }
    }
}
