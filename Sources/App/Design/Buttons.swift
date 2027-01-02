import AppKit
import LivingColor
import SwiftUI

/// How every button answers. It has one shape behind it, and the pointer, a press and being selected change only how
/// strongly that shape is lit. The values are in `DS.Light`, the rules in docs/DESIGN.md.
struct PressStyle: PrimitiveButtonStyle {
    enum Kind {
        /// The one main action: a lit ring.
        case ring
        /// A button with a fill of its own.
        case tonal
        /// A symbol, a tab or a row: nothing but the symbol or the words until the pointer comes.
        case quiet
        /// Words that lead somewhere, such as the artist's name.
        case link
        /// Something with a look of its own, such as a cover: nothing behind it, it only sinks.
        case bare
    }
    var depth = DS.Depth.key
    var kind = Kind.quiet
    var shape = AnyShape(RoundedRectangle(DS.Radius.row))
    var isSelected = false
    /// Its window is behind others, so what is selected there is lit less.
    var isBehind = false
    /// A pill of glass, which sinks as a whole.
    var isGlass = false
    /// False in a list that is one stop for the keyboard and draws the ring itself.
    var hasRing = true
    /// How far the shape reaches beyond the button's own edge.
    var outset = 0.0
    /// How far beyond its edge it can still be touched, for what looks small. Nothing moves for it.
    var reach = EdgeInsets()
    func makeBody(configuration: Configuration) -> some View { KeyedButton(configuration: configuration, style: Inner(style: self)) }
    private struct Inner: ButtonStyle {
        let style: PressStyle
        func makeBody(configuration: Configuration) -> some View { PressBody(configuration: configuration, style: style) }
    }
}

/// A button that tells its look when the keyboard is on it, and has no blue ring from the system. Both only work from
/// around the button: a button style is inside of what has the keyboard, and there `isFocused` stays false.
struct KeyedButton<Style: ButtonStyle>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let style: Style
    @FocusState private var hasKeyboard: Bool
    var body: some View {
        Button(configuration).buttonStyle(style).environment(\.hasKeyboard, hasKeyboard).focused($hasKeyboard).focusEffectDisabled()
    }
}
extension EnvironmentValues {
    @Entry var hasKeyboard = false
    /// Whether the button around it is pressed.
    @Entry var isDown = false
    /// Off in the equalizer's black and white, where nothing shines.
    @Entry var glows = true
}

/// Whether somebody goes through the controls with the keyboard. Only then the white ring is shown: a window that
/// has just opened puts its first control in focus by itself, and nobody asked for a ring there.
@MainActor @Observable final class Keyboard {
    static let shared = Keyboard()
    var isUsed = false
    @ObservationIgnored private var monitor: Any?
    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated { Keyboard.shared.see(event.type == .keyDown ? event.keyCode : nil) }
            return event
        }
    }
    /// Tab begins it, and a press of the mouse or a finger ends it.
    func see(_ key: UInt16?) {
        let isOn = key == nil ? false : key == 48 ? true : isUsed
        if isOn != isUsed { isUsed = isOn }
    }
}

/// Whether the keyboard is on a button. Then Space belongs to that button and not to play and pause.
@MainActor enum ButtonFocus { static var count = 0 }

private struct PressBody: View {
    let configuration: ButtonStyleConfiguration
    let style: PressStyle
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCovered) private var isCovered
    @State private var isHovered = false

    var body: some View {
        Pressed(configuration: configuration) { isDown in
            let light = light(isDown)
            configuration.label.environment(\.isDown, isDown)
                .underline(style.kind == .link && isHovered && isEnabled)
                .background { if style.kind != .link, style.kind != .bare { Lit(shape: style.shape, light: light, outset: style.outset, isComing: isHovered || isDown) } }
                .modifier(Glass(isOn: style.isGlass))
                .contentShape(Reach(by: style.reach))
                .scaleEffect(isDown && !isStill ? style.depth : 1)
                .opacity(!isEnabled && !isCovered ? 0.38 : style.kind == .link && isDown ? 0.82 : 1)
        }
        .focusRing(style.kind == .link ? AnyShape(RoundedRectangle(DS.Radius.thumb)) : style.shape, outset: style.outset, sides: style.kind == .link ? 2 : 0, isOn: style.hasRing)
        .pointerStyle(style.kind == .link && isEnabled ? .link : nil)
        .onHover { isHovered = $0 }
    }

    /// There only while it is lit: a list has dozens of rows on the screen, and nearly all of them are dark.
    private struct Lit: View {
        let shape: AnyShape
        let light: Double, outset: Double
        let isComing: Bool
        var body: some View {
            ZStack { if light > 0 { shape.fill(.white).opacity(light).padding(-outset).transition(.opacity) } }
                .animation(isComing ? DS.Motion.hover : DS.Motion.hoverOut, value: light)
        }
    }
    private struct Glass: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View { if isOn { content.glassPill() } else { content } }
    }

    private func light(_ isDown: Bool) -> Double {
        let isHovered = isHovered && isEnabled
        return switch style.kind {
        case .tonal: DS.Light.tonal(isHovered: isHovered, isPressed: isDown)
        case .ring, .quiet: DS.Light.of(isHovered: isHovered, isPressed: isDown, isSelected: style.isSelected, isBehind: style.isBehind)
        case .link, .bare: 0
        }
    }
}

/// The pointer's light on a picture that is a button: over it, because nothing shows behind it.
struct PictureLight: ViewModifier {
    @State private var isHovered = false
    @Environment(\.isDown) private var isDown
    func body(content: Content) -> some View {
        content.overlay { Rectangle().fill(.white).opacity(DS.Light.of(isHovered: isHovered, isPressed: isDown, isSelected: false)).allowsHitTesting(false) }
            .onHover { isHovered = $0 }.animation(isHovered ? DS.Motion.hover : DS.Motion.hoverOut, value: isHovered)
    }
}

/// Tells its content whether the button is down. That stays on a moment longer than a quick click, or the eye would miss it.
private struct Pressed<Content: View>: View {
    let configuration: ButtonStyleConfiguration
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isDown = false
    var body: some View {
        content(isDown)
            .onChange(of: configuration.isPressed) { _, isPressed in if isPressed { withAnimation(isStill ? nil : DS.Motion.press) { isDown = true } } }
            .task(id: configuration.isPressed) {
                guard !configuration.isPressed, isDown else { return }
                try? await Task.sleep(for: DS.Motion.shortestPress)
                guard !Task.isCancelled else { return }
                withAnimation(isStill ? nil : DS.Motion.release) { isDown = false }
            }
    }
}

extension View {
    /// The white ring of the control the keyboard is on, instead of the system's blue one.
    /// - Parameter sides: how much farther it is at the left and right, for text without a shape of its own.
    func focusRing(_ shape: AnyShape, outset: Double = 0, sides: Double = 0, isOn: Bool = true) -> some View { modifier(FocusRing(shape: shape, outset: outset, sides: sides, isOn: isOn)) }
}
private struct FocusRing: ViewModifier {
    let shape: AnyShape
    let outset: Double, sides: Double
    let isOn: Bool
    @Environment(\.hasKeyboard) private var isFocused
    @State private var isCounted = false
    func body(content: Content) -> some View {
        let isShown = isOn && isFocused && Keyboard.shared.isUsed
        content
            .overlay { if isShown { shape.stroke(.white, lineWidth: 2).padding(-outset - 3).padding(.horizontal, -sides).allowsHitTesting(false) } }
            .onChange(of: isShown, initial: true) { _, isOn in count(isOn) }
            .onDisappear { count(false) }
    }
    private func count(_ isOn: Bool) {
        guard isOn != isCounted else { return }
        isCounted = isOn
        ButtonFocus.count += isOn ? 1 : -1
    }
}

/// Back and next: the symbol alone. Play and pause: a thin lit ring around it.
struct OutlineKey: View {
    enum Kind { case previous, play, pause, next }
    let kind: Kind
    var isUpright = false
    /// Less room, in a small window.
    var isTight = false
    /// The key that does the same, for the tooltip.
    var shortcut: String?
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCovered) private var isCovered

    var body: some View {
        Button(action: action) {
            if isMain {
                KeySymbol(kind: kind).fill(scheme.accentColor).frame(width: 36, height: 36)
                    .frame(width: isUpright ? 86 : isTight ? 96 : 128, height: isUpright && !isTight ? 110 : 80)
                    .overlay(RoundedRectangle(DS.Radius.key).strokeBorder(scheme.accentColor, lineWidth: DS.Size.ring))
                    .background { if isEnabled || isCovered { RoundedRectangle(DS.Radius.key).strokeBorder(scheme.accentColor, lineWidth: DS.Size.ring).shadow(color: scheme.accentColor.opacity(0.55), radius: 16) } }
                    .overlay { RunningPoint(starts: kind == .pause) }
            } else {
                KeySymbol(kind: kind).fill(DS.Ink.primary).frame(width: 36, height: 36).frame(width: isTight && !isUpright ? 56 : 86, height: !isUpright ? 80 : isTight ? 48 : 66)
            }
        }
        .buttonStyle(PressStyle(kind: isMain ? .ring : .quiet, shape: AnyShape(RoundedRectangle(DS.Radius.key))))
        .accessibilityLabel(name)
        // A control that does nothing says why.
        .tip(isEnabled || isCovered ? name : isMain ? "No music to play yet" : "Nothing is playing", shortcut: isEnabled || isCovered ? shortcut : nil)
    }
    private var isMain: Bool { kind == .play || kind == .pause }
    private var name: String { switch kind { case .previous: "Previous"; case .play: "Play"; case .pause: "Pause"; case .next: "Next" } }
}

/// When the music starts out of silence, one bright point runs once around the ring.
private struct RunningPoint: View {
    let starts: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var runs = 0
    private static var last = Date.distantPast
    var body: some View {
        Color.clear.keyframeAnimator(initialValue: 1.0, trigger: runs) { _, part in
            Around(part: part).stroke(.white, style: StrokeStyle(lineWidth: DS.Size.ring, lineCap: .round)).shadow(color: .white.opacity(0.8), radius: 5)
                .opacity(part >= 1 ? 0 : min(1, 6 * min(part, 1 - part)))
        } keyframes: { _ in
            MoveKeyframe(0)
            CubicKeyframe(1, duration: DS.Motion.treat)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .onChange(of: starts) {
            guard starts, !isStill, Date.now.timeIntervalSince(Self.last) > DS.Motion.treatRest else { return }
            Self.last = .now
            runs += 1
        }
    }
    private struct Around: Shape {
        let part: Double
        func path(in rect: CGRect) -> Path { RoundedRectangle(DS.Radius.key).path(in: rect.insetBy(dx: DS.Size.ring / 2, dy: DS.Size.ring / 2)).trimmedPath(from: max(0, part - 0.05), to: part) }
    }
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
    /// It doesn't work for what plays.
    var isCrossed = false
    var height = 60.0
    var shortcut: String?
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @Environment(\.glows) private var glows
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCovered) private var isCovered
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 23, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? scheme.accentColor : DS.Ink.primary)
                .overlay { if isCrossed { Capsule().fill(DS.Ink.primary).frame(width: 2.5, height: 32).rotationEffect(.degrees(45)).shadow(color: .black, radius: 1) } }
                .shadow(color: isOn && glows ? scheme.accentColor.opacity(0.55) : .clear, radius: 8)
                .frame(width: DS.Size.mode, height: height)
                .overlay(alignment: .bottom) {
                    Group {
                        if let kind, isOn { Text(kind).font(DS.Font.tiny).textCase(.uppercase).fixedSize() } else { Circle().frame(width: 5, height: 5).opacity(isOn ? 1 : 0) }
                    }
                    .foregroundStyle(accentText).frame(height: 12)
                }
        }
        .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular))))
        .animation(DS.Motion.press, value: isOn)
        .tip(isEnabled || isCovered ? "\(name): \(value)" : "\(name): nothing is playing", shortcut: isEnabled || isCovered ? shortcut : nil)
        .accessibilityLabel(name).accessibilityValue(value).accessibilityAddTraits(.isToggle)
    }
}

/// On or off in a panel: a small lamp switch with its name.
struct LampSwitch: View {
    let name: String
    let isOn: Bool
    /// False where the name stands at the other end of the row.
    var showsName = true
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(name.uppercased()).font(DS.Font.label).tracking(1).lineLimit(1).fixedSize().foregroundStyle(DS.Ink.primary)
            // Or the capitals would be read out letter by letter. `textCase` would put the label in capitals too.
            .accessibilityLabel(name) }
            .buttonStyle(LampStyle(isOn: isOn, showsName: showsName))
            .accessibilityLabel(name).accessibilityValue(isOn ? "On" : "Off").accessibilityAddTraits(.isToggle)
    }
}
private struct LampStyle: PrimitiveButtonStyle {
    let isOn: Bool, showsName: Bool
    func makeBody(configuration: Configuration) -> some View { KeyedButton(configuration: configuration, style: Inner(isOn: isOn, showsName: showsName)) }
    private struct Inner: ButtonStyle {
        let isOn: Bool, showsName: Bool
        func makeBody(configuration: Configuration) -> some View { Lamp(configuration: configuration, isOn: isOn, showsName: showsName) }
    }
    private struct Lamp: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool, showsName: Bool
        @Environment(\.glows) private var glows
        @Environment(\.scheme) private var scheme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isCovered) private var isCovered
        @State private var isHovered = false
        var body: some View {
            Pressed(configuration: configuration) { isDown in
                HStack(spacing: 10) {
                    Capsule(style: .circular).fill(.black).overlay(Capsule(style: .circular).strokeBorder(.white.opacity(isHovered && isEnabled ? 0.35 : 0.2), lineWidth: 1))
                        .overlay(alignment: isOn ? .trailing : .leading) {
                            Circle().fill(isOn ? scheme.accentColor : DS.Ink.off).frame(width: 19, height: 19).scaleEffect(isDown ? 0.9 : 1).padding(3.5)
                                .shadow(color: isOn && glows ? scheme.accentColor.opacity(0.7) : .clear, radius: 6)
                        }
                        .frame(width: 50, height: 26).focusRing(AnyShape(Capsule(style: .circular)))
                    if showsName { configuration.label }
                }
                .frame(minHeight: DS.Size.touch, alignment: .leading).contentShape(Rectangle()).opacity(isEnabled || isCovered ? 1 : 0.38)
            }
            .onHover { isHovered = $0 }
            .animation(DS.Motion.hover, value: isHovered).animation(DS.Motion.select, value: isOn)
        }
    }
}

/// A glass capsule with a symbol, a text or both.
struct PillButton: View {
    var title: String?
    var symbol: String?
    var isOn = false
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) }
                if let title { Text(title).lineLimit(1) }
            }
            .font(DS.Font.strong).foregroundStyle(isOn ? accentText : DS.Ink.primary)
            .padding(.horizontal, title == nil ? 0 : 18)
            .frame(minWidth: DS.Size.field, minHeight: DS.Size.field)
        }
        .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular)), isGlass: true)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Play, Shuffle and the like on a page. The first one is lit.
struct ActionButton: View {
    let title: String
    /// For where there is little room. Empty if the symbol says it alone.
    var short: String?
    var symbol: String?
    var isMain = false
    /// Leads away without doing anything, such as Cancel: only the words until the pointer comes.
    var isQuiet = false
    var ink = DS.Ink.primary
    /// Lit while what it starts is going on, such as Shuffle.
    var isOn = false
    /// "Added", shown in the button for a moment after a click, for what happens elsewhere on the screen.
    var done: String?
    var help: String?
    /// Said instead while it is switched off: what is missing.
    var why: String?
    /// For what can turn out to be impossible. If so, the button doesn't say that it is done.
    var tries: (() -> Bool)?
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCovered) private var isCovered
    @State private var clicks = 0
    @State private var isDone = false
    /// Switched off it has no color. Below an open panel it keeps it.
    private var isAlive: Bool { isEnabled || isCovered }
    var body: some View {
        Button {
            action()
            if tries?() != false, done != nil { isDone = true; clicks += 1 }
        } label: {
            ZStack {
                words(short ?? title, symbol).opacity(isDone ? 0 : 1)
                // Always there, so that the button keeps its width.
                if let done { words(short == "" ? "" : done, "checkmark").opacity(isDone ? 1 : 0).accessibilityHidden(!isDone) }
            }
            .font(DS.Font.strong).lineLimit(1).fixedSize()
            .foregroundStyle((isMain || isOn || isDone) && isAlive ? accentText : ink)
            .padding(.horizontal, short == nil ? 20 : 14).frame(minHeight: DS.Size.touch)
            .overlay(Capsule(style: .circular).strokeBorder(isMain ? isAlive ? scheme.accentColor : DS.Ink.primary : .clear, lineWidth: DS.Size.ring))
        }
        .buttonStyle(PressStyle(kind: isMain ? .ring : isQuiet ? .quiet : .tonal, shape: AnyShape(Capsule(style: .circular))))
        .animation(DS.Motion.hover, value: isDone)
        .task(id: clicks) {
            guard isDone, (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            isDone = false
        }
        .tip(isAlive ? help ?? title : why ?? help ?? title)
        .accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
    private func words(_ text: String, _ symbol: String?) -> some View {
        HStack(spacing: 7) {
            if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .bold)).contentTransition(.symbolEffect(.replace)) }
            if !text.isEmpty { Text(text) }
        }
    }
}

/// One choice of a few, in a capsule. One thumb lies under the chosen word and slides to the next.
struct SegmentBar<Value: Hashable>: View {
    let options: [(Value, String)]
    let selected: Value?
    var isGlass = true
    var isSmall = false
    /// Takes all the width there is, in equal parts.
    var isWide = false
    /// Longer names for the tooltip and VoiceOver.
    var explain: ((Value) -> String)?
    /// Why it is switched off, for the tooltip.
    var why: String?
    let choose: (Value) -> Void
    @State private var thumb = ThumbMover()
    var body: some View {
        let height = (isSmall ? 36 : DS.Size.field) - 6
        let keys = HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let isOn = value == selected
                Button { thumb.go(to: Optional(value)); choose(value) } label: {
                    Text(title).font(isSmall || isWide ? .system(size: 13.5, weight: .semibold) : DS.Font.strong).lineLimit(1).fixedSize()
                        .padding(.horizontal, isWide ? 8 : isSmall ? 12 : 18).frame(maxWidth: isWide ? .infinity : nil)
                        .frame(height: height)
                }
                .buttonStyle(SegmentStyle(isOn: isOn, reach: .reach(from: height)))
                .thumbPlace(Optional(value))
                .modifier(Explained(text: explain?(value), why: why))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .animation(DS.Motion.hover, value: selected)
        .slidingThumb(thumb, at: selected)
        if isGlass { keys.glassPill() } else { keys.background(Capsule(style: .circular).fill(DS.Ink.fillFaint)) }
    }
}
private struct Explained: ViewModifier {
    let text: String?, why: String?
    func body(content: Content) -> some View { if let text { content.tip(why ?? text).accessibilityLabel(text) } else { content } }
}
/// A word in such a bar, and a preset in the equalizer's.
struct SegmentStyle: PrimitiveButtonStyle {
    let isOn: Bool
    var reach = EdgeInsets()
    func makeBody(configuration: Configuration) -> some View { KeyedButton(configuration: configuration, style: Inner(isOn: isOn, reach: reach)) }
    private struct Inner: ButtonStyle {
        let isOn: Bool
        let reach: EdgeInsets
        func makeBody(configuration: Configuration) -> some View { Segment(configuration: configuration, isOn: isOn, reach: reach) }
    }
    private struct Segment: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool
        let reach: EdgeInsets
        @Environment(\.accessibilityReduceMotion) private var isStill
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false
        var body: some View {
            let isLit = isHovered && isEnabled
            Pressed(configuration: configuration) { isDown in
                configuration.label.foregroundStyle(isOn || isLit ? DS.Ink.primary : DS.Ink.secondary)
                    .background {
                        // Over the thumb only what the pointer and a press add to it.
                        let light = DS.Light.of(isHovered: isLit, isPressed: isDown, isSelected: isOn), under = isOn ? DS.Light.of(isHovered: false, isPressed: false, isSelected: true) : 0
                        Capsule(style: .circular).fill(.white.opacity((light - under) / (1 - under)))
                    }
                    .contentShape(Reach(by: reach))
                    .scaleEffect(isDown && !isStill ? DS.Depth.key : 1)
            }
            .focusRing(.capsule)
            .onHover { isHovered = $0 }.animation(isHovered ? DS.Motion.hover : DS.Motion.hoverOut, value: isHovered)
        }
    }
}
