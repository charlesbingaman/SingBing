import AppKit
import LivingColor
import SwiftUI

/// The design system's values, from docs/DESIGN.md and docs/design-system/tokens.json, in points on a
/// 1728 pt wide window. Views use these names and no numbers of their own.
enum DS {
    enum Radius { static let piece = 38.0, panel = 28.0, cover = 28.0, key = 26.0, row = 14.0, thumb = 14.0, tile = 14.0, item = 8.0 }
    enum Space { static let xs = 4.0, s = 8.0, m = 12.0, n = 16.0, l = 24.0, xl = 32.0 }
    enum Size {
        static let strip = 152.0, stripUpright = 180.0
        /// At least so much stays free between the strip and the window's edge, and so high is the place of the window's three buttons.
        static let stripRoom = 10.0, titleBar = 32.0
        /// Nothing that can be touched is smaller.
        static let touch = 44.0, mode = 50.0
        /// The line of a lit ring.
        static let ring = 2.0
        /// Up Next and Queue in a row: how large they look, the space between them, and how wide a row has to be to have room for them.
        static let rowKey = 32.0, rowKeyGap = 12.0, rowWithKeys = 440.0
        static let topBar = 46.0, songHead = 64.0, rail = 250.0, queue = 466.0, stageCover = 432.0, thumb = 52.0, row = 54.0
        /// A song with its cover, or with its number alone, and the space between two songs.
        static let songRow = 66.0, numberRow = 52.0, rowGap = 2.0, field = 46.0
        static let stripCover = 93.0, rollerWidth = 172.0, rollerHeight = 96.0
        /// Menus: an item for the pointer, the widest line, and the space to the window's edge.
        static let menuItem = 36.0, menuWidth = 420.0, menuEdge = 8.0
        /// Scroll bars: at rest, under the pointer, from the card's edge, the shortest, and how far the content fades.
        static let bar = 6.0, barWide = 10.0, barEdge = 4.0, barLeast = 36.0, fade = 24.0
        /// The slider: its track, and its thumb at rest, under the pointer and held.
        /// The voice bar of karaoke is used from across a room: its height, its thumb, and the space around that.
        static let voiceBar = 72.0, voiceKnob = 56.0, voiceEdge = 8.0
        static let track = 6.0, knob = 22.0, knobHovered = 24.0, knobHeld = 26.0
    }
    enum Font {
        private static func display(_ size: Double) -> SwiftUI.Font { .system(size: size, weight: .heavy).width(.condensed) }
        static let stage = display(76), title = display(52), titleCard = display(42), titleSmall = display(34), heading = display(26)
        static let by = SwiftUI.Font.system(size: 24, weight: .regular)
        static let row = SwiftUI.Font.system(size: 17, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 17, weight: .medium)
        static let strong = SwiftUI.Font.system(size: 16, weight: .semibold)
        static let small = SwiftUI.Font.system(size: 14.5, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 12.5, weight: .medium)
        static let label = SwiftUI.Font.system(size: 13, weight: .semibold, design: .monospaced)
        /// The name on the edge of a card that is arranged.
        static let tag = SwiftUI.Font.system(size: 11, weight: .medium, design: .monospaced)
        static let tiny = SwiftUI.Font.system(size: 10, weight: .bold, design: .monospaced)
        static let number = SwiftUI.Font.system(size: 14.5, weight: .medium, design: .monospaced)
        static let time = SwiftUI.Font.system(size: 20, weight: .medium, design: .monospaced)
        static let level = SwiftUI.Font.system(size: 36, weight: .semibold, design: .monospaced)
        static let lyric = SwiftUI.Font.system(size: 29, weight: .medium)
        /// Karaoke: what is sung grows with the page, and the small words beside it are read from across a room.
        static func sung(_ size: Double) -> SwiftUI.Font { display(size) }
        static let far = SwiftUI.Font.system(size: 17, weight: .medium, design: .monospaced)
        static let untimed = SwiftUI.Font.system(size: 55, weight: .bold)
    }
    enum Ink {
        /// The second number is for Increase Contrast. The Mac asks for it again when that is switched.
        private static func white(_ part: Double, _ strong: Double) -> Color { shade(NSColor(white: 1, alpha: part), NSColor(white: 1, alpha: strong)) }
        /// The Mac makes a high contrast appearance only while that is switched on, so tests say it here.
        nonisolated(unsafe) static var strongForTests = false
        private static func shade(_ normal: NSColor, _ strong: NSColor) -> Color {
            Color(nsColor: NSColor(name: nil) { look in
                let isStrong = look.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]).map { $0 == .accessibilityHighContrastAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
                return isStrong || strongForTests ? strong : normal
            })
        }
        static let primary = Color.white, secondary = white(0.82, 1), tertiary = white(0.62, 0.9), off = white(0.38, 0.6)
        static let line = white(0.14, 0.5), edge = white(0.22, 0.75)
        /// What a control wears at rest. How it answers the pointer is in `Light`.
        static let fill = Color.white.opacity(0.14), fillFaint = Color.white.opacity(0.07), fillStrong = Color.white.opacity(0.22)
        /// The opaque ground of what is being dragged: #1E2026 with 8% white over it.
        static let lifted = Color(.sRGB, red: 48 / 255, green: 50 / 255, blue: 55 / 255)
        /// Selected text, a tooltip's ground, and a scroll bar at rest and under the pointer.
        static let selection = Color.white.opacity(0.28), tip = Color.black.opacity(0.88), bar = Color.white.opacity(0.3), barLit = Color.white.opacity(0.45)
        static let lampOff = white(0.2, 0.45), waveRest = white(0.3, 0.55), waveLit = white(0.48, 0.75)
        static let scrim = shade(NSColor(srgbRed: 10 / 255, green: 12 / 255, blue: 18 / 255, alpha: 0.55), NSColor(srgbRed: 10 / 255, green: 12 / 255, blue: 18 / 255, alpha: 0.85))
        /// Over the window while a panel is open.
        static let veil = Color.black.opacity(0.45)
        /// Under frosted glass, so that small text can be read on any song's colors. `Scheme.Card.frosted` counts on it.
        static let frost = Color.black.opacity(0.35)
        static let stripTop = Color(.sRGB, red: 0x19 / 255, green: 0x1A / 255, blue: 0x1F / 255), stripBottom = Color(.sRGB, red: 0x0B / 255, green: 0x0C / 255, blue: 0x0F / 255)
        /// Between the pieces in a window, where the Mac is set to reduce transparency.
        static let plainGap = Color(.sRGB, red: 0x17 / 255, green: 0x17 / 255, blue: 0x17 / 255)
        static let stripEdge = white(0.13, 0.7), solid = Color(.sRGB, red: 0x14 / 255, green: 0x16 / 255, blue: 0x1C / 255)
        static let ridge = Color(.sRGB, red: 0x4A / 255, green: 0x4C / 255, blue: 0x55 / 255), groove = Color(.sRGB, red: 0x17 / 255, green: 0x18 / 255, blue: 0x1C / 255)
        static let warn = Color(.sRGB, red: 1, green: 0xB0 / 255, blue: 0x20 / 255), error = Color(.sRGB, red: 1, green: 0x6B / 255, blue: 0x6B / 255)
    }
    /// How strongly the one shape behind a control is lit, in white. States change this number and nothing else.
    enum Light {
        static func of(isHovered: Bool, isPressed: Bool, isSelected: Bool, isNow: Bool = false, isBehind: Bool = false) -> Double {
            let rest = isSelected ? (isBehind ? 0.14 : 0.22) : isNow ? 0.13 : 0
            if isPressed { return rest == 0 ? 0.14 : rest + 0.08 }
            return isHovered ? (rest == 0 ? 0.07 : rest + 0.04) : rest
        }
        /// A button with a fill of its own. The pointer and a press add to it what they add everywhere.
        static func tonal(isHovered: Bool, isPressed: Bool) -> Double { isPressed ? 0.21 : isHovered ? 0.14 : 0.07 }
    }
    /// How far a press sinks. A row, a line and a cover are so large that the same part of them would be a jump, so they sink less.
    enum Depth { static let row = 0.985, key = 0.96 }
    /// Two springs for the whole app: `move` for a view, a panel or a menu that arrives, and `carry` for whatever is dragged, dropped, flies or snaps.
    /// The words of the song, in the card and on the stage. A line is laid out once, and the one that is sung is only drawn larger.
    enum Words {
        static let size = 32.0, height = 40.0, grown = 1.25, gap = 14.0, foot = 48.0
        /// Lines are broken at this part of the width, so that the large one always fits.
        static let width = 0.8
        /// Where the line that is sung rests in the card.
        static let place = 0.33
        static let glow = 0.45, blur = 18.0
        /// The stage: the line that is sung, how large the two others are beside it, and the space above and below it.
        static let stage = 43.0, stageQuiet = 26.0 / 43, above = 12.0, below = 14.0, stageWidth = 0.46, stageHeight = 46.0, stageFoot = 28.0
        /// The soft black field behind the three lines: how far it reaches past the words, where it fades out, and how it takes another size.
        static let fieldSides = 48.0, fieldEnds = 32.0, fieldFade = 64.0, fieldLeast = 320.0, fieldGlide = Animation.easeInOut(duration: 0.35)
        /// How white a line is that was sung, that is still to come, and on the stage before and after the one that is sung.
        static let past = 0.38, coming = 0.62, before = 0.46, after = 0.66
        /// The chip under the line that the pointer is on: how far it reaches past the words.
        static let chipSides = 12.0, chipEnds = 6.0, chipTime = 56.0
        static let untimed = SwiftUI.Font.system(size: 29, weight: .medium), time = SwiftUI.Font.system(size: 13, design: .monospaced)
        static func font(_ size: Double, isHeavy: Bool = false) -> SwiftUI.Font { .system(size: size, weight: isHeavy ? .bold : .semibold) }

        static let press = Animation.easeOut(duration: 0.08), chipOut = Animation.easeOut(duration: 0.18), fadeBack = Animation.easeOut(duration: 0.2), calm = Animation.easeOut(duration: 0.25)
        /// The stage: how far a line comes up or leaves, and how long that takes. The one that leaves is gone before the next one is in its place.
        static let rise = 12.0, away = 24.0, arrive = Animation.easeOut(duration: 0.25).delay(0.1), leaveUp = Animation.easeOut(duration: 0.12), leave = Animation.easeOut(duration: 0.6)
        static let light = Motion.carry, dim = Animation.easeOut(duration: 0.45)
        /// The text glides on to the next line, or back to the song from farther away.
        static let glide = Animation.spring(response: 0.55, dampingFraction: 1), back = Animation.spring(response: 0.7, dampingFraction: 1)
        /// Where it is too far to glide, one place fades into the other. Each half takes this long.
        static let cut = 0.07
        /// Seconds: how long the words stay where somebody scrolled them, and until the chip comes back after that.
        static let rest = 4.0, settled = 0.15
    }
    enum Motion {
        static let press = Animation.easeOut(duration: 0.09), release = Animation.spring(duration: 0.18)
        static let hover = Animation.easeOut(duration: 0.12), hoverOut = Animation.easeOut(duration: 0.12), select = Animation.easeOut(duration: 0.25)
        /// Dragging: a row is picked up, the others move apart, and it lands.
        static let carry = Animation.spring(response: 0.3, dampingFraction: 0.84), lift = carry, part = carry, land = carry
        /// Instead of any of these where motion is reduced.
        static let still = Animation.easeOut(duration: 0.2)
        /// The movement, or the short fade if the Mac is set to reduce motion. For code outside of a view, and for views that don't ask for that themselves.
        @MainActor static func calm(_ movement: Animation = move) -> Animation { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? still : movement }
        /// A notice comes sooner than it goes.
        static let noticeIn = Animation.easeOut(duration: 0.2), noticeOut = Animation.easeOut(duration: 0.3)
        /// A click can be over in 50 ms. Its look isn't.
        static let shortestPress = Duration.milliseconds(140)
        /// One thing in place of another.
        static let swap = Animation.easeInOut(duration: 0.16)
        /// A line of the lyrics: the old one is gone before the new one comes up, so the two are never read on top of each other.
        static let lineOut = Animation.easeOut(duration: 0.12), lineIn = Animation.easeOut(duration: 0.2).delay(0.12), lineRise = 8.0
        /// How long a finger rests on something, in seconds: until a row can be carried, until the menu of what can't be carried opens, and until the menu of a row opens.
        static let holdLift = 0.25, hold = 0.4, holdRow = 0.6
        static let stillAfter = 4.0, fadeAway = Animation.easeOut(duration: 0.3)
        /// Small answers for fun: how long one takes at most, and how long until the same one may come again.
        static let treat = 0.6, treatRest = 10.0
        /// The color goes out after the last song.
        static let breathOut = Animation.easeInOut(duration: 8)
        /// Seconds that the pointer rests before a tooltip or a submenu, and that a scroll bar stays.
        static let tipWait = 0.6, noteWait = 0.4, submenuWait = 0.15, barStay = 0.8
        static let moveTime = 0.35, moveDamping = 0.85
        static let move = Animation.spring(response: moveTime, dampingFraction: moveDamping)
        /// Work whose end nobody knows: how long the light takes across, and how long nothing shows, because most of it is over by then.
        static let sweep = 1.4, sweepWait = 0.3
        /// How long the roller shows its number after it was turned.
        static let numberStay = 1.2
    }
}

extension EnvironmentValues {
    @Entry var scheme = Scheme.resting
    @Entry var glassStyle = GlassStyle.clear
    /// What small text stands on.
    var card: Scheme.Card { glassStyle == .frosted && !accessibilityReduceTransparency ? .frosted : .clear }
    /// The accent for text under 20 points. Larger text, rings and fills take `scheme.accentColor`.
    var accentText: Color { scheme.accentTextColor(on: card) }
    /// A panel lies over it. It can't be used, but it also isn't switched off, so it keeps its look.
    @Entry var isCovered = false
}

extension RoundedRectangle {
    init(_ radius: Double) { self.init(cornerRadius: radius, style: .continuous) }
}
extension AnyShape {
    static func corners(_ radius: Double) -> AnyShape { AnyShape(RoundedRectangle(radius)) }
    static var capsule: AnyShape { AnyShape(Capsule(style: .circular)) }
    static var circle: AnyShape { AnyShape(Circle()) }
}

/// Where a control can be touched, if that is more than what is seen of it.
struct Reach: Shape {
    var by = EdgeInsets()
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - by.leading, y: rect.minY - by.top, width: rect.width + by.leading + by.trailing, height: rect.height + by.top + by.bottom))
    }
}
extension EdgeInsets {
    /// As much above and below as a control of this height needs to be touched well.
    static func reach(from height: Double) -> EdgeInsets { let more = max(0, (DS.Size.touch - height) / 2); return EdgeInsets(top: more, leading: 0, bottom: more, trailing: 0) }
}

/// The glass that cards, pills and panels are made of.
struct GlassPanel<S: InsettableShape>: ViewModifier {
    let shape: S
    var isInteractive = false
    @Environment(\.glassStyle) private var style
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    func body(content: Content) -> some View {
        let style = isOpaque ? .solid : style
        // One chain for all three, so that another glass doesn't build every card anew.
        content
            .background(style == .clear ? DS.Ink.scrim : style == .solid ? DS.Ink.solid : DS.Ink.frost, in: shape)
            .glassEffect(style == .solid ? .identity : style == .clear ? .clear.interactive(isInteractive) : .regular.interactive(isInteractive), in: shape)
            .overlay(shape.strokeBorder(DS.Ink.edge, lineWidth: 1))
    }
}

/// The page or the strip. In full screen both float on black with round corners. In a window they run to its
/// edge, whose corners the Mac rounds, and only the corners at the gap between them are round.
struct PieceShape: InsettableShape {
    /// The side that faces the other piece. Nil if all corners are round.
    let inner: Edge?
    /// The side that faces the menu beside it, if that is open.
    var beside: Edge?
    var inset = 0.0
    func path(in rect: CGRect) -> Path {
        func radius(_ sides: Edge...) -> Double { inner == nil || [inner, beside].contains { $0.map(sides.contains) ?? false } ? max(DS.Radius.piece - inset, 0) : 0 }
        return UnevenRoundedRectangle(topLeadingRadius: radius(.top, .left), bottomLeadingRadius: radius(.bottom, .left), bottomTrailingRadius: radius(.bottom, .right), topTrailingRadius: radius(.top, .right), style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: inset))
    }
    func inset(by amount: CGFloat) -> PieceShape { PieceShape(inner: inner, beside: beside, inset: inset + amount) }
}

extension Edge {
    var opposite: Edge { switch self { case .top: .bottom; case .bottom: .top; case .left: .right; case .right: .left } }
}

extension View {
    /// What lies behind an open panel: no click, no key, no Tab and no VoiceOver gets there.
    /// The container stays while its content is hidden and shown again. Without it VoiceOver finds the whole page where the keyboard is.
    func covered(_ isCovered: Bool) -> some View { disabled(isCovered).environment(\.isCovered, isCovered).accessibilityElement(children: .contain).accessibilityHidden(isCovered) }
    /// Switched off, at 38 percent, also while a panel lies over it.
    func unavailable(_ isOff: Bool) -> some View { disabled(isOff).transformEnvironment(\.isCovered) { if isOff { $0 = false } } }
    func glassPanel(_ radius: Double = DS.Radius.panel) -> some View { modifier(GlassPanel(shape: RoundedRectangle(radius))) }
    /// For what lies on top of a page: nearly opaque, because text must never stand on text.
    func overlayPanel(_ radius: Double = DS.Radius.panel) -> some View {
        background(DS.Ink.solid.opacity(0.9), in: RoundedRectangle(radius)).glassEffect(.regular, in: RoundedRectangle(radius))
            .overlay(RoundedRectangle(radius).strokeBorder(DS.Ink.edge, lineWidth: 1)).shadow(color: .black.opacity(0.7), radius: 26, y: 20)
    }
    func glassPill() -> some View { modifier(GlassPanel(shape: Capsule(style: .circular), isInteractive: true)) }
    func labelStyle() -> some View { font(DS.Font.label).tracking(1.3).textCase(.uppercase).foregroundStyle(DS.Ink.tertiary).lineLimit(1) }
}

extension NSOpenPanel {
    /// The system's own chooser, as dark as the app around it whatever the Mac is set to.
    static func dark() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.appearance = NSAppearance(named: .darkAqua)
        return panel
    }
}

extension AnyTransition {
    /// For one line of the lyrics in place of another.
    @MainActor static func line(isStill: Bool) -> AnyTransition {
        if isStill { return .identity }
        return .asymmetric(insertion: .offset(y: DS.Motion.lineRise).combined(with: .opacity).animation(DS.Motion.lineIn), removal: .opacity.animation(DS.Motion.lineOut))
    }
}
