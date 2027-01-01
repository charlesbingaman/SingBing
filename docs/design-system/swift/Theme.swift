// SingBing design system, stage 1. Source of truth: tokens.json.
// Written without a macOS compiler. Expect small fixes on first build.
import SwiftUI

/// The four colors composed per album. Everything else in Theme is fixed.
struct Scheme: Equatable, Sendable {
    var deep: Color
    var field1: Color
    var field2: Color
    var accent: Color
    var pairing: Pairing = .invent

    static let idle = Scheme(deep: Color(hex: 0x0A0B0E), field1: Color(hex: 0x2A2D36),
                             field2: Color(hex: 0x1B1D24), accent: Color(hex: 0xE8E6DF))
    /// Test values from the prototype ("Echo" pairing).
    static let sampleEcho = Scheme(deep: Color(hex: 0x050B16), field1: Color(hex: 0x1D4F9C),
                                   field2: Color(hex: 0x0E7C86), accent: Color(hex: 0xFFB547), pairing: .echo)
}

enum Pairing: String, CaseIterable, Sendable, Codable {
    case echo, counterpoint, ember, lift, mediate, shade, anchor, invent
    var title: String { rawValue.capitalized }
}

private struct SchemeKey: EnvironmentKey { static let defaultValue = Scheme.idle }
extension EnvironmentValues {
    var scheme: Scheme {
        get { self[SchemeKey.self] }
        set { self[SchemeKey.self] = newValue }
    }
}

enum Theme {
    // MARK: Fixed color roles
    static let black = Color.black
    static let ink = Color.white
    static let ink2 = Color.white.opacity(0.82)
    static let ink3 = Color.white.opacity(0.62)
    static let inkOff = Color.white.opacity(0.38)
    static let onAccent = Color(hex: 0x111111)
    static let glassFill = Color(red: 10/255, green: 12/255, blue: 18/255).opacity(0.30)
    static let glassStroke = Color.white.opacity(0.22)
    static let glassHighlight = Color.white.opacity(0.30)
    static let glassSolid = Color(hex: 0x14161C)          // Reduce Transparency
    static let fill1 = Color.white.opacity(0.07)
    static let fill2 = Color.white.opacity(0.14)
    static let fillSelected = Color.white.opacity(0.22)
    static let hairline = Color.white.opacity(0.14)
    static let stripTop = Color(hex: 0x191A1F)
    static let stripBottom = Color(hex: 0x0B0C0F)
    static let stripStroke = Color.white.opacity(0.13)
    static let lampOff = Color.white.opacity(0.20)
    static let waveRest = Color.white.opacity(0.30)
    static let warn = Color(hex: 0xFFB020)
    static let error = Color(hex: 0xFF6B6B)
    static let ok = Color(hex: 0x4CD08A)

    // MARK: Radii (always .continuous)
    enum Radius {
        static let piece: CGFloat = 38   // page piece, strip
        static let card: CGFloat = 28    // glass cards, large cover, Command+K panel
        static let key: CGFloat = 26     // transport keys, strip cover, roller
        static let row: CGFloat = 14     // rows, thumbnails, inputs
    }

    // MARK: Spacing
    enum Space {
        static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12
        static let s4: CGFloat = 16, s5: CGFloat = 24, s6: CGFloat = 32
        static let gapPiece: CGFloat = 14          // user range 8...24
        static let touchMin: CGFloat = 44
    }

    // MARK: Sizes
    enum Size {
        static let stripHeight: CGFloat = 152, stripWidth: CGFloat = 180
        static let topBarHeight: CGFloat = 62
        static let keyWidth: CGFloat = 86, keyHeight: CGFloat = 80, keyPlayWidth: CGFloat = 128
        static let keyGlyph: CGFloat = 36, ringStroke: CGFloat = 3
        static let stripCover: CGFloat = 93
        static let rollerWidth: CGFloat = 172, rollerHeight: CGFloat = 96
        static let waveHeight: CGFloat = 64, waveBar: CGFloat = 3, waveGap: CGFloat = 3
        static let rowHeight: CGFloat = 66, thumb: CGFloat = 52
        static let sideMenuWidth: CGFloat = 250, queueWidth: CGFloat = 466
        static let nowPlayingCover: CGFloat = 432, paletteWidth: CGFloat = 760
    }

    // MARK: Type. System font only: condensed heavy titles, SF Pro text, SF Mono numbers.
    enum TypeStyle {
        static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.condensed) }
        static let titleStage = display(76), titlePage = display(52), titleCard = display(42), titleSide = display(34)
        static let lyricNow = Font.system(size: 43, weight: .bold)
        static let lyric = Font.system(size: 29, weight: .medium)
        static let headline = Font.system(size: 26, weight: .regular)
        static let rowTitle = Font.system(size: 20, weight: .semibold)
        static let body = Font.system(size: 18, weight: .medium)
        static let control = Font.system(size: 17, weight: .semibold)
        static let caption = Font.system(size: 16, weight: .medium)
        static let time = Font.system(size: 20, weight: .medium, design: .monospaced).monospacedDigit()
        static let facts = Font.system(size: 16, weight: .medium, design: .monospaced)
        static let label = Font.system(size: 14, weight: .semibold, design: .monospaced)   // uppercase, tracking 1.4
        static let level = Font.system(size: 36, weight: .semibold, design: .monospaced)
    }

    // MARK: Motion
    enum Motion {
        static let press = Animation.easeOut(duration: 0.09)
        static let release = Animation.spring(response: 0.18, dampingFraction: 0.8)
        static let hover = Animation.easeOut(duration: 0.12)
        static let panel = Animation.spring(response: 0.35, dampingFraction: 0.85)
        static let schemeChange = Animation.easeInOut(duration: 0.6)
        static let coverArrive = Animation.easeInOut(duration: 0.4)
        static let pressScale: CGFloat = 0.96
        /// Drift period: 8 bars, clamped to 10...34 s. No tempo gives 34 s.
        static func driftPeriod(bpm: Double?) -> Double {
            guard let bpm, bpm > 0 else { return 34 }
            return min(34, max(10, 8 * 4 * 60 / bpm))
        }
        /// Bar swell depth. pace 0...1 (slow to fast). Beat trust under 0.35 or protected songs give 0.
        static func swellAmount(preset: MotionPreset, pace: Double, beatTrust: Double) -> Double {
            guard beatTrust >= 0.35 else { return 0 }
            switch preset {
            case .still, .calm: return 0
            case .standard: return (0.03 + 0.07 * pace) * beatTrust
            case .vivid: return 0.14 * beatTrust
            }
        }
    }
}

enum MotionPreset: String, CaseIterable, Sendable, Codable { case calm, standard, vivid, still }
enum StripEdge: String, CaseIterable, Sendable, Codable {
    case top, bottom, leading, trailing
    var isVertical: Bool { self == .leading || self == .trailing }
}
enum GapStyle: String, CaseIterable, Sendable, Codable { case black, scheme, desktop }

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

extension Text {
    /// Mono uppercase label, ink-3.
    func labelStyle() -> some View {
        self.font(Theme.TypeStyle.label).tracking(1.4).textCase(.uppercase).foregroundStyle(Theme.ink3)
    }
}

// MARK: Surfaces

/// Glass card: Liquid Glass with the scrim that keeps text readable over the field.
struct GlassCard: ViewModifier {
    var radius: CGFloat = Theme.Radius.card
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency {
            content.background(Theme.glassSolid, in: shape)
                .overlay(shape.strokeBorder(Theme.glassStroke, lineWidth: 1))
        } else {
            content
                .background(Theme.glassFill, in: shape)
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(Theme.glassStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.7), radius: 26, y: 20)
        }
    }
}

/// The solid strip surface. Not glass.
struct StripSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.piece, style: .continuous)
        content
            .background(LinearGradient(colors: [Theme.stripTop, Theme.stripBottom], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(Theme.stripStroke, lineWidth: 1))
            .overlay(alignment: .top) {
                shape.stroke(Color.white.opacity(0.16), lineWidth: 1).mask(
                    LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.12)))
            }
    }
}

extension View {
    func glassCard(radius: CGFloat = Theme.Radius.card) -> some View { modifier(GlassCard(radius: radius)) }
    func stripSurface() -> some View { modifier(StripSurface()) }
}
