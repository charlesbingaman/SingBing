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
            PopItem("Show artist") { self.open(.apple(.artist(one))) }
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

/// Up Next and Queue, where a row has room for them while the pointer is on it.
struct QueueKeys: View {
    let next: () -> Void, last: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            key("text.line.first.and.arrowtriangle.forward", "Add to Up Next", "⌘↩", next)
            key("text.append", "Add to Queue", "⌥↩", last)
        }
    }
    private func key(_ symbol: String, _ name: String, _ shortcut: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).frame(width: 32, height: 32) }
            .buttonStyle(PressStyle(shape: AnyShape(Circle()))).tip(name, shortcut: shortcut).accessibilityLabel(name)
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
    @State private var isHovered = false
    var body: some View {
        let isArtist = hit.kind == .artists, isNow = if case .song(let one) = hit { app.apple.isNow(one) } else { false }
        let isStarting = if case .song(let one) = hit { app.apple.starting == one.id } else { false }
        let canPlay = if case .song(let one) = hit { app.apple.canPlay(one) } else { true }
        Button(action: action) {
            HStack(spacing: DS.Space.m) {
                CatalogArt(picture: hit.picture, name: hit.coverName, isRound: isArtist, radius: DS.Radius.item).frame(width: PanelSize.tile, height: PanelSize.tile)
                    .overlay { if isNow || isStarting { RoundedRectangle(DS.Radius.item).fill(.black.opacity(0.5)).overlay { if isStarting { StartingDots() } else { NowBars() } } } }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(hit.title).font(DS.Font.row).foregroundStyle(isNow ? scheme.accentColor : canPlay ? DS.Ink.primary : DS.Ink.off)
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
        .buttonStyle(PressStyle(depth: 0.985, isSelected: isSelected)).onHover { isHovered = $0 }
        .popMenu { app.menu(of: hit, leave: leave) }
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
    var body: some View {
        HStack(spacing: DS.Space.s) {
            if warns { Image(systemName: "wifi.slash").font(DS.Font.strong).foregroundStyle(DS.Ink.warn) }
            Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2)
            if let link { Button(action: link.action) { Text(link.title).font(DS.Font.small).foregroundStyle(scheme.accentColor).frame(minHeight: DS.Size.touch) }.buttonStyle(PressStyle(kind: .link)) }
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
