// The names the app's views already use, mapped onto the real values in Theme.swift.
// Keep one Scheme type: if LivingColor already declares `Scheme` and `\.scheme`, delete the
// `Scheme`, `Pairing`, `SchemeKey` and `EnvironmentValues.scheme` declarations in Theme.swift
// and make sure LivingColor's Scheme exposes deep, field1, field2, accent as Color.
import SwiftUI

enum DS {
    enum Radius {
        static let piece: CGFloat = 38, panel: CGFloat = 28, cover: CGFloat = 28
        static let key: CGFloat = 26, row: CGFloat = 14, thumb: CGFloat = 14
    }
    enum Space {
        static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 24, xl: CGFloat = 32
        static let gap: CGFloat = 14        // between pieces; user range 8...24
        static let group: CGFloat = 16      // label to its list
    }
    enum Size {
        static let strip: CGFloat = 152, stripUpright: CGFloat = 180, touch: CGFloat = 44, topBar: CGFloat = 62
        static let row: CGFloat = 66, thumb: CGFloat = 52, sideMenu: CGFloat = 250, queue: CGFloat = 466
        static let nowPlayingCover: CGFloat = 432, palette: CGFloat = 760
    }
    enum Font {
        static let title = Theme.TypeStyle.titlePage          // 52 condensed heavy; stage title is display(76)
        static let heading = Theme.TypeStyle.titleSide        // 34 condensed heavy
        static let by = Theme.TypeStyle.headline              // 26 regular, artist line under a title
        static let body = Theme.TypeStyle.body                // 18 medium
        static let strong = Theme.TypeStyle.rowTitle          // 20 semibold
        static let small = Theme.TypeStyle.caption            // 16 medium
        static let label = Theme.TypeStyle.label              // 14 mono semibold, capitals, tracking 1.4
        static let number = Theme.TypeStyle.time              // 20 mono medium, tabular
        static let lyric = Theme.TypeStyle.lyric              // 29 medium
        static let lyricNow = Theme.TypeStyle.lyricNow        // 43 bold
        static let search = SwiftUI.Font.system(size: 22, weight: .medium)
        static func display(_ size: CGFloat) -> SwiftUI.Font { Theme.TypeStyle.display(size) }
    }
    enum Ink {
        static let primary = Theme.ink, secondary = Theme.ink2, tertiary = Theme.ink3, off = Theme.inkOff
        static let line = Theme.hairline, fill = Theme.fill2, fillStrong = Theme.fillSelected, hover = Theme.fill1
    }
}

typealias GlassPanel = GlassCard
typealias OutlineKey = TransportKeys
typealias WaveBar = ProgressBar
extension View { func glassPanel(radius: CGFloat = DS.Radius.panel) -> some View { modifier(GlassCard(radius: radius)) } }

/// Ten lamps, lit from the bottom. Also used inside VolumeRoller.
struct LevelLamps: View {
    var level: Double                   // 0...1
    var accent: Color
    var body: some View {
        VStack(spacing: 4) {
            ForEach((0..<10).reversed(), id: \.self) { i in
                let lit = level * 10 > Double(i) + 0.001
                Capsule().fill(lit ? accent : Theme.lampOff).frame(width: 9, height: 5)
                    .shadow(color: lit ? accent.opacity(0.8) : .clear, radius: 4)
            }
        }
    }
}
