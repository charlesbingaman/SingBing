import LivingColor
import Shared
import SwiftUI

/// Measures of the search panel, from docs/design-system/SEARCH.md. Everything stands `inset` from the panel's edge, and every
/// corner is the panel's corner less its distance from that edge.
enum SearchSize {
    static let inset = 14.0, corner = DS.Radius.panel - inset
    /// What stands in a row: a picture at its left, and how round that is.
    static let into = 8.0, tile = 38.0, tileCorner = corner - into, gap = 14.0, end = 14.0
    static let field = 56.0, glass = 20.0, clear = 24.0, foot = 48.0, pill = 30.0
    static let row = 54.0, top = 76.0, topTile = 60.0, light = 160.0
    /// A group's label, and the space above and below it. Above Apple's part there is more.
    static let label = 16.0, above = 18.0, aboveApple = 26.0, below = 6.0
    static let fadeFoot = 32.0, tail = 8.0, nothing = 120.0
    /// The covers of an empty search: how wide, how far apart, and how far the highlight reaches around one.
    static let cover = 104.0, coverGap = 17.0, coverWords = 44.0, around = 6.0
    static let coverRow = around * 2 + cover + coverWords
    /// The panel in the window: from its top, its largest part of the height, and the least space at the sides.
    static let fromTop = 140.0, part = 0.72, sides = 24.0, narrow = 560.0
}

extension DS.Font {
    static let typed = SwiftUI.Font.system(size: 22, weight: .medium), topResult = SwiftUI.Font.system(size: 20, weight: .semibold)
    static let groupLabel = SwiftUI.Font.system(size: 12, weight: .semibold, design: .monospaced), count = SwiftUI.Font.system(size: 15, weight: .medium, design: .monospaced)
}

/// The playing song's colors in dark glass.
struct SearchGlass: ViewModifier {
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(DS.Radius.panel), ground: Float = isOpaque ? 1 : 0.6, wash = scheme.wash(ground: ground, parts: (0.2, 0.12))
        content
            .background {
                ZStack {
                    shape.fill(scheme.groundColor).opacity(Double(ground))
                    shape.fill(LinearGradient(colors: [scheme.field1Color.opacity(0.2 * wash), scheme.field2Color.opacity(0.12 * wash)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }.animation(.easeInOut(duration: 0.6), value: scheme)
            }
            .glassEffect(isOpaque ? .identity : .regular, in: shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.5), radius: 30, y: 24)
    }
}

/// The one highlight of the panel, where Return acts. It is drawn once below all rows and glides between them.
struct SearchLight: View {
    /// In the list. Nil if nothing is chosen.
    let frame: CGRect?
    let accent: Color
    let isPressed: Bool
    /// On something that can't be used now.
    let isOff: Bool
    /// The song's whole cover has rounder corners than a row.
    let isCover: Bool
    let glides: Bool
    @Environment(\.appearsActive) private var isInFront
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        if let frame {
            let shape = RoundedRectangle(isCover ? DS.Radius.tile + SearchSize.around : SearchSize.corner)
            shape.fill(.white.opacity(isInFront ? 0.06 : 0.14))
                .overlay { shape.fill(accent).opacity(!isInFront || isOff ? 0 : isPressed ? 0.26 : 0.18) }
                .scaleEffect(isPressed && !isStill ? DS.Depth.row : 1)
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                .animation(!glides ? nil : DS.Motion.carry, value: frame)
                .animation(DS.Motion.hover, value: isPressed).animation(DS.Motion.select, value: accent)
                .id(isStill ? frame.minY + frame.minX * 10000 : 0).transition(.opacity.animation(.easeOut(duration: 0.1)))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A row of the search. It has no fill of its own, because the panel's one highlight lies below it.
struct SearchRow<Front: View, End: View>: View {
    let title: Text
    let detail: String
    var isTop = false, isSelected = false
    let pressed: (Bool) -> Void
    let action: () -> Void
    @ViewBuilder let front: Front
    @ViewBuilder let end: End
    var body: some View {
        let tile = isTop ? SearchSize.topTile : SearchSize.tile
        Button(action: action) {
            HStack(spacing: SearchSize.gap) {
                front.frame(width: tile, height: tile)
                VStack(alignment: .leading, spacing: isTop ? 2 : 1) {
                    title.font(isTop ? DS.Font.topResult : DS.Font.row)
                    // On the highlight the quiet white would be too pale.
                    if !detail.isEmpty { Text(detail).font(DS.Font.small).foregroundStyle(isSelected ? DS.Ink.secondary : DS.Ink.tertiary) }
                }.lineLimit(1)
                Spacer(minLength: DS.Space.s)
                HStack(spacing: 10) { end }.font(DS.Font.count).foregroundStyle(isSelected ? DS.Ink.secondary : DS.Ink.tertiary)
            }
            .padding(.leading, SearchSize.into).padding(.trailing, SearchSize.end).frame(height: isTop ? SearchSize.top : SearchSize.row)
            .background { Down(tell: pressed) }
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare)).focusable(false)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Tells the panel that the button around it is pressed.
struct Down: View {
    let tell: (Bool) -> Void
    @Environment(\.isDown) private var isDown
    var body: some View { Color.clear.onChange(of: isDown) { tell(isDown) } }
}

/// A song that was heard, as a cover with two lines.
struct SearchCover: View {
    let track: Track
    let isSelected: Bool, isNow: Bool
    let pressed: (Bool) -> Void
    let action: () -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                CoverArt(cover: track.cover, name: track.coverName, radius: DS.Radius.tile).overlay { if isNow { NowVeil(radius: DS.Radius.tile) } }.frame(width: SearchSize.cover, height: SearchSize.cover).padding(.bottom, 7)
                Text(track.title).font(DS.Font.small).foregroundStyle(isNow ? scheme.accentColor : DS.Ink.primary)
                HStack(spacing: 6) {
                    Text(track.artist).font(DS.Font.caption).foregroundStyle(isSelected ? DS.Ink.secondary : DS.Ink.tertiary)
                    SourceMark(track, isLit: isSelected || isNow)
                }
            }
            .lineLimit(1).frame(width: SearchSize.cover, height: SearchSize.cover + SearchSize.coverWords, alignment: .topLeading)
            .background { Down(tell: pressed) }
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare, reach: EdgeInsets(top: SearchSize.around, leading: SearchSize.around, bottom: SearchSize.around, trailing: SearchSize.around))).focusable(false)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Over the cover of the song that plays.
struct NowVeil: View {
    var radius = SearchSize.tileCorner
    var isStarting = false
    var body: some View { RoundedRectangle(radius).fill(.black.opacity(0.45)).overlay { if isStarting { StartingDots() } else { NowBars(isOnCover: true) } } }
}

/// The square in front of a command.
struct CommandTile: View {
    let symbol: String
    let isLit: Bool
    @Environment(\.scheme) private var scheme
    var body: some View {
        Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(isLit ? scheme.accentColor : DS.Ink.secondary)
            .frame(width: SearchSize.tile, height: SearchSize.tile).background(RoundedRectangle(SearchSize.tileCorner).fill(.white.opacity(0.08))).accessibilityHidden(true)
    }
}

/// A key and what it does.
struct KeyWord: Hashable {
    let key: String, word: String
    init(_ key: String, _ word: String) { (self.key, self.word) = (key, word) }
    @MainActor var text: Text { Text("\(Text(key).font(DS.Font.number)) \(Text(word).font(DS.Font.small))") }
}

enum SearchWords {
    /// The title with the letters that were typed a little brighter than the rest.
    @MainActor static func title(_ title: String, for words: String) -> Text {
        var text = AttributedString(title)
        text.foregroundColor = DS.Ink.secondary
        for part in matches(in: title, for: words) { if let range = Range(part, in: text) { text[range].foregroundColor = DS.Ink.primary } }
        return Text(text)
    }
    /// Where the words begin a word of the title.
    static func matches(in title: String, for words: String) -> [Range<String.Index>] {
        words.split(whereSeparator: \.isWhitespace).flatMap { word -> [Range<String.Index>] in
            var all: [Range<String.Index>] = [], from = title.startIndex
            while let found = title.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<title.endIndex), !found.isEmpty {
                if found.lowerBound == title.startIndex || !title[title.index(before: found.lowerBound)].isAlphanumeric { all.append(found) }
                from = found.upperBound
            }
            return all
        }
    }
    /// How well a name answers the words: 3 is the same, 2 begins with them, 1 has them at the start of a later word.
    static func fit(_ name: String, _ words: String) -> Int {
        let name = name.folded, words = words.folded.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return 0 }
        return name == words ? 3 : name.hasPrefix(words) ? 2 : name.contains(" " + words) ? 1 : 0
    }
}
private extension Character { var isAlphanumeric: Bool { isLetter || isNumber } }
