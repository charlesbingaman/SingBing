import LivingColor
import SwiftUI

/// The design system's values, from docs/DESIGN.md and docs/design-system/tokens.json, in points on a
/// 1728 pt wide window. Views use these names and no numbers of their own.
enum DS {
    enum Radius { static let piece = 38.0, panel = 28.0, cover = 28.0, key = 26.0, row = 14.0, thumb = 14.0, tile = 14.0 }
    enum Space { static let xs = 4.0, s = 8.0, m = 12.0, n = 16.0, l = 24.0, xl = 32.0 }
    enum Size {
        static let strip = 152.0, stripUpright = 180.0
        /// Nothing that can be touched is smaller.
        static let touch = 44.0, mode = 50.0
        static let topBar = 62.0, rail = 250.0, queue = 466.0, stageCover = 432.0, thumb = 52.0, row = 54.0
        static let stripCover = 93.0, rollerWidth = 172.0, rollerHeight = 96.0
    }
    enum Font {
        private static func display(_ size: Double) -> SwiftUI.Font { .system(size: size, weight: .heavy).width(.condensed) }
        static let stage = display(76), title = display(52), titleCard = display(42), titleSmall = display(34), heading = display(26)
        static let by = SwiftUI.Font.system(size: 24, weight: .regular)
        static let row = SwiftUI.Font.system(size: 17, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 17, weight: .medium)
        static let strong = SwiftUI.Font.system(size: 16, weight: .semibold)
        static let small = SwiftUI.Font.system(size: 14.5, weight: .medium)
        static let label = SwiftUI.Font.system(size: 13, weight: .semibold, design: .monospaced)
        static let tiny = SwiftUI.Font.system(size: 10, weight: .bold, design: .monospaced)
        static let number = SwiftUI.Font.system(size: 14.5, weight: .medium, design: .monospaced)
        static let time = SwiftUI.Font.system(size: 20, weight: .medium, design: .monospaced)
        static let level = SwiftUI.Font.system(size: 36, weight: .semibold, design: .monospaced)
        static let lyric = SwiftUI.Font.system(size: 29, weight: .medium)
        static let lyricNow = SwiftUI.Font.system(size: 43, weight: .bold)
        static let search = SwiftUI.Font.system(size: 26, weight: .regular)
    }
    enum Ink {
        static let primary = Color.white, secondary = Color.white.opacity(0.82), tertiary = Color.white.opacity(0.62), off = Color.white.opacity(0.38)
        static let line = Color.white.opacity(0.14), edge = Color.white.opacity(0.22)
        static let hover = Color.white.opacity(0.13), fill = Color.white.opacity(0.14), fillStrong = Color.white.opacity(0.24), fillPressed = Color.white.opacity(0.36)
        static let lampOff = Color.white.opacity(0.2), waveRest = Color.white.opacity(0.3)
        static let scrim = Color(.sRGB, red: 10 / 255, green: 12 / 255, blue: 18 / 255, opacity: 0.55)
        static let stripTop = Color(.sRGB, red: 0x19 / 255, green: 0x1A / 255, blue: 0x1F / 255), stripBottom = Color(.sRGB, red: 0x0B / 255, green: 0x0C / 255, blue: 0x0F / 255)
        static let stripEdge = Color.white.opacity(0.13), solid = Color(.sRGB, red: 0x14 / 255, green: 0x16 / 255, blue: 0x1C / 255)
        static let ridge = Color(.sRGB, red: 0x4A / 255, green: 0x4C / 255, blue: 0x55 / 255), groove = Color(.sRGB, red: 0x17 / 255, green: 0x18 / 255, blue: 0x1C / 255)
        static let warn = Color(.sRGB, red: 1, green: 0xB0 / 255, blue: 0x20 / 255), error = Color(.sRGB, red: 1, green: 0x6B / 255, blue: 0x6B / 255)
    }
    enum Motion {
        static let press = Animation.easeOut(duration: 0.09), release = Animation.spring(duration: 0.18)
        static let hover = Animation.easeOut(duration: 0.12)
        /// A click can be over in 50 ms. Its look isn't.
        static let shortestPress = Duration.milliseconds(140)
        static let move = Animation.spring(response: 0.35, dampingFraction: 0.85)
    }
}

extension EnvironmentValues {
    @Entry var scheme = Scheme.resting
    @Entry var glassStyle = GlassStyle.clear
}

extension RoundedRectangle {
    init(_ radius: Double) { self.init(cornerRadius: radius, style: .continuous) }
}

/// The glass that cards, pills and panels are made of.
struct GlassPanel<S: InsettableShape>: ViewModifier {
    let shape: S
    var isInteractive = false
    @Environment(\.glassStyle) private var style
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let style = isOpaque ? .solid : style
        // One chain for all three, so that another glass doesn't build every card anew.
        content
            .background(style == .clear ? DS.Ink.scrim : style == .solid ? DS.Ink.solid : .clear, in: shape)
            .glassEffect(style == .solid ? .identity : style == .clear ? .clear.interactive(isInteractive) : .regular.interactive(isInteractive), in: shape)
            .overlay(shape.strokeBorder(contrast == .increased ? .white.opacity(0.7) : DS.Ink.edge, lineWidth: 1))
    }
}

/// The page or the strip. In full screen both float on black with round corners. In a window they run to its
/// edge, whose corners the Mac rounds, and only the corners at the gap between them are round.
struct PieceShape: InsettableShape {
    /// The side that faces the other piece. Nil if all corners are round.
    let inner: Edge?
    var inset = 0.0
    func path(in rect: CGRect) -> Path {
        func radius(_ sides: Edge...) -> Double { inner.map(sides.contains) ?? true ? max(DS.Radius.piece - inset, 0) : 0 }
        return UnevenRoundedRectangle(topLeadingRadius: radius(.top, .left), bottomLeadingRadius: radius(.bottom, .left), bottomTrailingRadius: radius(.bottom, .right), topTrailingRadius: radius(.top, .right), style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: inset))
    }
    func inset(by amount: CGFloat) -> PieceShape { PieceShape(inner: inner, inset: inset + amount) }
}

extension Edge {
    var opposite: Edge { switch self { case .top: .bottom; case .bottom: .top; case .left: .right; case .right: .left } }
}

extension View {
    func glassPanel(_ radius: Double = DS.Radius.panel) -> some View { modifier(GlassPanel(shape: RoundedRectangle(radius))) }
    /// For what lies on top of a page: nearly opaque, because text must never stand on text.
    func overlayPanel(_ radius: Double = DS.Radius.panel) -> some View {
        background(DS.Ink.solid.opacity(0.9), in: RoundedRectangle(radius)).glassEffect(.regular, in: RoundedRectangle(radius))
            .overlay(RoundedRectangle(radius).strokeBorder(DS.Ink.edge, lineWidth: 1)).shadow(color: .black.opacity(0.7), radius: 26, y: 20)
    }
    func glassPill() -> some View { modifier(GlassPanel(shape: Capsule(style: .circular), isInteractive: true)) }
    func labelStyle() -> some View { font(DS.Font.label).tracking(1.3).textCase(.uppercase).foregroundStyle(DS.Ink.tertiary).lineLimit(1) }
}
