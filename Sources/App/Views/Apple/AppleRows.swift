import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

extension CatalogHit {
    var title: String { switch self { case .song(let one): one.song.title; case .album(let one): one.title; case .artist(let one): one.name; case .list(let one): one.name } }
    var picture: CatalogPicture? { switch self { case .song(let one): one.picture; case .album(let one): one.picture; case .artist(let one): one.picture; case .list(let one): one.picture } }
    var isExplicit: Bool { switch self { case .song(let one): one.isExplicit; case .album(let one): one.isExplicit; default: false } }
    var detail: String {
        let parts = switch self {
        case .song(let one): [one.song.artist, one.song.album]
        case .album(let one): [one.isSingle ? "Single" : "Album", one.artist, one.year.map(String.init) ?? ""]
        case .artist: ["Artist"]
        case .list(let one): ["Playlist", one.curator]
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// For a cover made from the name.
    var coverName: String {
        switch self { case .song(let one): one.coverName; case .album(let one): one.title + " " + one.artist; case .artist(let one): one.name; case .list(let one): one.name }
    }
}
extension CatalogTrack { var coverName: String { song.album.isEmpty ? song.title + " " + song.artist : song.album + " " + (albumArtist.isEmpty ? song.artist : albumArtist) } }

extension AppModel {
    /// What a menu on something from Apple's catalog offers. Nothing here changes Apple Music.
    /// - Parameter leave: closes the panel that the menu is in, as the keys for the same things do.
    @PopItems func menu(of hit: CatalogHit, play: (() -> Void)? = nil, leave: @escaping () -> Void = {}) -> [PopItem] {
        let canPlay = if case .song(let one) = hit { apple.canPlay(one) } else { apple.hasSubscription }
        if case .artist(let one) = hit {
            PopItem("Show Artist") { self.open(.apple(.artist(one))) }
        } else {
            PopItem("Play", isDisabled: !canPlay) { leave(); if let play { play() } else { self.apple.use(hit, .play) } }
            PopItem("Add to Up Next", isDisabled: !canPlay) { leave(); self.apple.use(hit, .next) }
            PopItem("Add to Queue", isDisabled: !canPlay) { leave(); self.apple.use(hit, .last) }
        }
        if case .song(let one) = hit {
            PopItem.divider
            if !one.song.album.isEmpty { PopItem("Go to Album") { self.open(.apple(.album(CatalogAlbum(of: one)))) } }
            PopItem("Go to Artist") { self.open(.apple(.artist(CatalogArtist(of: one)))) }
        }
    }
    func carried(_ hit: CatalogHit) -> Carry.Item? {
        if case .artist = hit { return nil }
        if case .song(let one) = hit, !apple.canPlay(one) { return nil }
        let count = if case .album(let one) = hit { max(one.count, 1) } else { 1 }
        return Carry.Item(title: hit.title, detail: hit.detail, cover: nil, coverName: hit.coverName, count: count) { await self.apple.songs(of: hit) }
    }
}

/// Up Next and Queue, where a row has room for them while the pointer is on it. They look small, and a finger still finds them.
struct QueueKeys: View {
    let next: () -> Void, last: () -> Void
    /// Beyond the edge of a key: above and below, at its free side, and toward the other key, where the two meet in the middle.
    private nonisolated static let around = (DS.Size.touch - DS.Size.rowKey) / 2, inner = DS.Size.rowKeyGap / 2, outer = 2 * around - inner
    @State private var id = UUID()
    var body: some View {
        HStack(spacing: DS.Size.rowKeyGap) {
            key("text.line.first.and.arrowtriangle.forward", "Add to Up Next", "⌘↩", EdgeInsets(top: Self.around, leading: Self.outer, bottom: Self.around, trailing: Self.inner), next)
            key("text.badge.plus", "Add to Queue", "⌥↩", EdgeInsets(top: Self.around, leading: Self.inner, bottom: Self.around, trailing: Self.outer), last)
        }
        // So that the row leaves the clicks on them alone.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).insetBy(dx: -Self.outer, dy: -Self.around) } action: { RowKeys.places[id] = $0 }
        .onDisappear { RowKeys.places[id] = nil }
    }
    private func key(_ symbol: String, _ name: String, _ shortcut: String, _ reach: EdgeInsets, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.rowKey, height: DS.Size.rowKey) }
            .buttonStyle(PressStyle(shape: .circle, reach: reach)).tip(name, shortcut: shortcut).accessibilityLabel(name)
    }
}

/// The same two in a row of one's own songs. Their place is always kept, so that nothing moves when they come, and narrow lists have none.
struct QueueSlot: View {
    let isShown: Bool
    let next: () -> Void, last: () -> Void
    @Environment(\.rowsHaveKeys) private var hasRoom
    var body: some View {
        if hasRoom {
            Color.clear.frame(width: 2 * DS.Size.rowKey + DS.Size.rowKeyGap, height: DS.Size.rowKey).overlay { if isShown { QueueKeys(next: next, last: last) } }
        }
    }
}
extension EnvironmentValues {
    /// The rows of this list are wide enough for the two keys.
    @Entry var rowsHaveKeys = false
}
extension View {
    /// Measured once for the whole list, so that the rows don't each do it.
    func givesRowsKeys() -> some View { modifier(GivesRowsKeys()) }
}
private struct GivesRowsKeys: ViewModifier {
    @State private var hasRoom = false
    func body(content: Content) -> some View {
        content.environment(\.rowsHaveKeys, hasRoom).onGeometryChange(for: Bool.self) { $0.size.width >= DS.Size.rowWithKeys } action: { hasRoom = $0 }
    }
}

/// Something from Apple's catalog in Command+K.
struct AppleHitRow: View {
    let hit: CatalogHit
    let isSelected: Bool
    var leave: () -> Void = {}
    let action: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @State private var isHovered = false
    var body: some View {
        let isArtist = hit.kind == .artists, isNow = if case .song(let one) = hit { app.apple.isNow(one) } else { false }
        let isStarting = if case .song(let one) = hit { app.apple.starting == one.id } else { false }
        let canPlay = if case .song(let one) = hit { app.apple.canPlay(one) } else { true }
        Button(action: action) {
            HStack(spacing: DS.Space.m) {
                CatalogArt(picture: hit.picture, name: hit.coverName, isRound: isArtist, radius: DS.Radius.item).frame(width: PanelSize.tile, height: PanelSize.tile)
                    .overlay { if isNow || isStarting { RoundedRectangle(DS.Radius.item).fill(.black.opacity(0.45)).overlay { if isStarting { StartingDots() } else { NowBars(isOnCover: true) } } } }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(hit.title).font(DS.Font.row).foregroundStyle(isNow && !isSelected ? accentText : canPlay ? DS.Ink.primary : DS.Ink.off)
                        if hit.isExplicit { ExplicitSign() }
                    }
                    Text(hit.detail).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                }.lineLimit(1)
                Spacer(minLength: DS.Space.s)
                StreamSign()
                end(isArtist, canPlay)
            }
            .padding(.horizontal, DS.Space.m).frame(height: DS.Size.row)
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isSelected)).onHover { isHovered = $0 }
        .popMenu(isRow: true) { app.menu(of: hit, leave: leave) }
        .modifier(Unavailable(text: canPlay ? nil : app.apple.whyNot))
        .accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    @ViewBuilder private func end(_ isArtist: Bool, _ canPlay: Bool) -> some View {
        if isArtist { Image(systemName: "chevron.right").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary) }
        else if isHovered || isSelected, canPlay, app.apple.hasSubscription { QueueKeys { app.apple.use(hit, .next) } last: { app.apple.use(hit, .last) } }
        else if case .song(let one) = hit { Text(clockText(one.song.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
        else if case .album(let one) = hit, one.count > 0 { Text("\(one.count) \(one.count == 1 ? "song" : "songs")").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
    }
}

/// The heading of Apple's part in Command+K.
struct AppleLabel: View {
    let state: AppleMusic.State
    var body: some View {
        HStack(spacing: 7) {
            StreamSign(ink: DS.Ink.tertiary).accessibilityHidden(true)
            Text("Apple Music").labelStyle()
            Spacer()
            Text(state == .slow ? "Still looking" : "Whole catalog").labelStyle().opacity(0.62)
        }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// One line in place of results, with at most one thing to do about it.
struct AppleLine: View {
    let text: String
    var warns = false
    var button: (title: String, action: () -> Void)?
    /// Words in the accent color instead of a button.
    var link: (title: String, action: () -> Void)?
    /// For a list whose keys lead to the button. `leave` goes back to where they came from.
    var focus: FocusState<Bool>.Binding?
    var leave: () -> Void = {}
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    var body: some View {
        HStack(spacing: DS.Space.s) {
            if warns { Image(systemName: "wifi.slash").font(DS.Font.strong).foregroundStyle(DS.Ink.warn) }
            Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2)
            if let link { Button(action: link.action) { Text(link.title).font(DS.Font.small).foregroundStyle(accentText).frame(minHeight: DS.Size.touch) }.buttonStyle(PressStyle(kind: .link)) }
            Spacer(minLength: 0)
            if let button, let focus {
                ActionButton(title: button.title, action: button.action).focusable(false)
                    .overlay { if focus.wrappedValue, Keyboard.shared.isUsed { Capsule(style: .circular).stroke(.white, lineWidth: 2).padding(-3).allowsHitTesting(false) } }
                    .focusable().focused(focus).focusEffectDisabled()
                    .onKeyPress(keys: [.return, .space]) { _ in button.action(); return .handled }
                    .onKeyPress(.upArrow) { leave(); return .handled }
            } else if let button { ActionButton(title: button.title, action: button.action) }
        }.frame(minHeight: DS.Size.row)
    }
}

extension AppleLine {
    /// Why there are no results, or nil if there may be some.
    @MainActor init?(_ app: AppModel, words: String) {
        let apple: AppleMusic = app.apple
        switch apple.state {
        case .idle, .asking, .slow, .ready: return nil
        case .offline: self.init(text: "Apple Music needs the internet. Your own music still works.", warns: true)
        case .notAsked: self.init(text: "Allow SingBing to use Apple Music to search the whole catalog.", button: ("Allow", { Task { await apple.allow() } }))
        case .refused: self.init(text: "Allow SingBing to use Apple Music to search the whole catalog.", button: ("Open settings", { apple.openPrivacySettings() }))
        case .failed: self.init(text: "Apple Music did not answer.", link: ("Try again", { apple.tryAgain() }))
        }
    }
}
