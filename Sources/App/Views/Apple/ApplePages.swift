import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// A page of Apple's catalog, in place of the library.
struct ApplePageView: View {
    let place: ApplePlace
    var body: some View {
        switch place {
        case .results(let words): AppleResultsPage(words: words)
        case .album, .artist, .list: AppleLoader(place: place)
        }
    }
}

/// The head shows at once from what the row knew, and the songs follow.
private struct AppleLoader: View {
    let place: ApplePlace
    @Environment(AppModel.self) private var app
    @State private var page: AppleMusic.Page?
    @State private var trouble: CatalogTrouble?
    @State private var tries = 0
    var body: some View {
        let page = page ?? app.apple.ready(place)
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                switch place {
                case .album(let album): AppleAlbumPage(album: album, page: { if case .album(let page)? = page { page } else { nil } }())
                case .list(let list): AppleListPage(list: list, page: { if case .list(let page)? = page { page } else { nil } }())
                case .artist(let artist): AppleArtistPage(artist: artist, page: { if case .artist(let page)? = page { page } else { nil } }())
                case .results: EmptyView()
                }
                if let trouble, page == nil { problem(trouble) } else if page == nil {
                    VStack(spacing: 2) { ForEach(0..<8, id: \.self) { WaitingRow(tile: 28, number: $0).frame(height: DS.Size.numberRow) } }.padding(.horizontal, 10)
                }
                if page != nil { AppleFoot() }
            }.padding(.bottom, DS.Space.l)
        }
        .pageScrollBar().followsPicks().keepsPlace()
        .task(id: [tries, app.apple.attempt]) {
            trouble = nil
            do {
                let first = try await app.apple.page(place)
                self.page = first
                if let all = await app.apple.rest(of: first, at: place), !Task.isCancelled { self.page = all }
            } catch { if !Task.isCancelled { trouble = CatalogTrouble(error) } }
        }
    }
    private func problem(_ trouble: CatalogTrouble) -> some View {
        switch trouble {
        case .offline: AppleLine(text: "Apple Music needs the internet. Your own music still works.", warns: true, link: ("Try again", { tries += 1 }))
        // Such as the album of a song in a playlist, before anything was searched for.
        case .notAllowed where app.apple.wasNeverAsked: AppleLine(text: "Allow SingBing to use Apple Music to see this.", button: ("Allow", { Task { await app.apple.allow() } }))
        case .notAllowed: AppleLine(text: "Allow SingBing to use Apple Music to see this.", button: ("Open settings", { app.apple.openPrivacySettings() }))
        case .notFound: AppleLine(text: "Apple Music doesn't have this any more.")
        case .noAnswer: AppleLine(text: "Apple Music did not answer.", link: ("Try again", { tries += 1 }))
        }
    }
}

private extension AppModel {
    /// The cover at the top of a page: smaller where the queue leaves little room for the buttons beside it.
    var appleCover: Double {
        let room = pageWidth - (queueIsShown ? 330 : 0)
        return room < 760 ? 88 : pageWidth < 1300 ? 130 : 190
    }
}

/// Once at the end of each page.
struct AppleFoot: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Text(app.apple.hasSubscription ? "Streamed from Apple Music. The visualizer and EQ cannot follow these songs." : "Playing these needs an Apple Music subscription.")
            .font(DS.Font.small).foregroundStyle(DS.Ink.off).padding(.top, DS.Space.s)
    }
}

/// Such as "Apple Music · Album · 2023 · 12 songs · 41 min".
private struct AppleHead: View {
    let parts: [String?]
    var body: some View {
        HStack(spacing: 7) {
            SourceMark(.all, size: 12, isLit: true, isStop: true)
            Text((["Apple Music"] + parts.compactMap { $0 }).joined(separator: " · ")).labelStyle().lineLimit(1).truncationMode(.tail)
        }
    }
    static func length(_ songs: [CatalogTrack]?) -> [String?] {
        guard let songs, !songs.isEmpty else { return [] }
        return [count(songs.count, "song"), "\(Int(songs.reduce(0) { $0 + $1.song.seconds } / 60)) min"]
    }
    static func count(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }
}

private struct AppleActions: View {
    let songs: [CatalogTrack]
    let source: QueueSource
    @Environment(AppModel.self) private var app
    var body: some View {
        let queue = app.player.queue, apple: AppleMusic = app.apple, isHere = queue.source == source && queue.current?.isAdded == false
        HeadButtons(isHere: isHere, isPlaying: isHere && app.player.isPlaying, isShuffled: isHere && queue.shuffle != .off,
                    why: songs.contains(where: apple.canPlay) ? nil : songs.isEmpty ? HeadButtons.noSongs : apple.whyNot,
                    play: { if isHere { app.player.togglePlay() } else if let first = songs.firstIndex(where: apple.canPlay) { apple.play(songs, at: first, from: source) } },
                    shuffle: { apple.shuffle(songs, from: source) }, next: { apple.playNext(songs); return true }, last: { apple.playLast(songs); return true })
    }
}

// MARK: Songs

/// A song of a page. It looks and answers like one of the library.
struct AppleSongRow: View {
    enum Style { case numbered, cover }
    let song: CatalogTrack
    let style: Style
    /// How often the same song stands above it.
    var before = 0
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @State private var isHovered = false
    var body: some View {
        let apple: AppleMusic = app.apple, shown = song.shown(before), isNow = apple.isNow(song), isStarting = apple.starting == song.id, canPlay = apple.canPlay(song)
        let isPicked = app.picks.ids.contains(shown.id), isOwn = apple.owned.track(for: song.song) != nil
        HStack(spacing: 14) {
            if style == .numbered {
                Group {
                    if isStarting { StartingDots() } else if isHovered, canPlay { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) }
                    else if isNow { NowBars() } else { Text(song.number.map(String.init) ?? "·") }
                }.font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 28, alignment: .leading)
            } else {
                CatalogArt(picture: song.picture, name: song.coverName).frame(width: DS.Size.thumb)
                    .overlay { if isNow || isStarting { RoundedRectangle(DS.Radius.thumb).fill(.black.opacity(0.45)).overlay { if isStarting { StartingDots() } else { NowBars(isOnCover: true) } } } }
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(song.song.title).font(DS.Font.row).foregroundStyle(!canPlay ? DS.Ink.off : isNow && !isPicked ? accentText : DS.Ink.primary)
                    if song.isExplicit { ExplicitSign() }
                }
                if style == .cover || song.song.artist != song.albumArtist { Text(song.song.artist).font(DS.Font.small).foregroundStyle(canPlay ? DS.Ink.secondary : DS.Ink.off) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if style == .cover, app.pageWidth > 1100 { Text(song.song.album).font(DS.Font.small).foregroundStyle(canPlay ? DS.Ink.secondary : DS.Ink.off).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            if !isOwn { SourceMark(song.canPlay ? .catalog : .gone, isLit: isHovered || isNow) }
            if isHovered, canPlay { QueueKeys { apple.playNext([song]) } last: { apple.playLast([song]) } }
            else { Text(clockText(song.song.seconds)).font(DS.Font.number).foregroundStyle(canPlay ? DS.Ink.tertiary : DS.Ink.off) }
        }
        .padding(.horizontal, 10)
        .frame(height: (style == .numbered ? DS.Size.numberRow : DS.Size.songRow) + (app.settings.choices.largeRows ? 10 : 0))
        .modifier(RowLook(isSelected: isPicked, isNow: isNow, isQuiet: !canPlay, isRinged: app.picks.isByKeys && Keyboard.shared.isUsed && app.picks.cursor == shown.id, isHovered: $isHovered, play: { if canPlay { play() } }) { keys in
            if keys.contains(.shift) { app.picks.extend(to: shown.id) } else if keys.contains(.command) { app.picks.toggle(shown.id) } else if keys.isEmpty { app.picks.clear() }
        })
        .carries { app.carried(.song(song)) }
        .popMenu(isRow: true) { app.menu(of: .song(song), play: play) }
        .modifier(Unavailable(text: canPlay ? nil : song.canPlay ? apple.whyNot : "Not available to stream"))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(song.song.title), \(song.song.artist)" + (canPlay ? "" : ", not available"))
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default) { if canPlay { play() } }
        .id(shown.id)
    }
}
struct Unavailable: ViewModifier {
    let text: String?
    func body(content: Content) -> some View { if let text { content.tip(text) } else { content } }
}

/// Songs one below the other, for the mouse, a finger and the arrow keys.
struct AppleSongs: View {
    let songs: [CatalogTrack]
    let source: QueueSource
    var style = AppleSongRow.Style.cover
    /// On a page with more than songs, the arrow keys go through these.
    var hasKeys = true
    /// The last one came on the screen.
    var atEnd: () -> Void = {}
    @Environment(AppModel.self) private var app
    var body: some View {
        let before = Self.repeats(songs)
        let rows = LazyVStack(spacing: 2) {
            ForEach(Array(songs.enumerated()), id: \.offset) { at, song in
                AppleSongRow(song: song, style: style, before: before[at]) { app.apple.play(songs, at: at, from: source) }.onAppear { if at == songs.count - 1 { atEnd() } }
            }
        }
        if hasKeys { rows.picks(zip(songs, before).map { $0.shown($1) }) { app.apple.play(songs, at: $0, from: source) } } else { rows }
    }
    /// A playlist can have a song twice.
    static func repeats(_ songs: [CatalogTrack]) -> [Int] {
        var seen: [String: Int] = [:]
        return songs.map { song in defer { seen[song.id, default: 0] += 1 }; return seen[song.id] ?? 0 }
    }
}

// MARK: Tiles

struct AppleTile: View {
    let hit: CatalogHit
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isHovered = false
    var body: some View {
        let isArtist = hit.kind == .artists
        Button { if let place = AppleMusic.place(hit) { app.open(.apple(place)) } } label: {
            VStack(alignment: isArtist ? .center : .leading, spacing: 3) {
                CatalogArt(picture: hit.picture, name: hit.coverName, isLarge: true, isRound: isArtist, radius: DS.Radius.tile)
                    .overlay { if !isArtist { RoundedRectangle(DS.Radius.tile).strokeBorder(.white.opacity(0.1), lineWidth: 1) } }
                    .overlay(alignment: .bottomTrailing) { if isHovered, !isArtist, app.apple.hasSubscription { playKey } }
                    .shadow(color: .black.opacity(isHovered ? 0.5 : 0), radius: 14, y: 12)
                    .scaleEffect(isHovered && !isStill ? 1.03 : 1).animation(DS.Motion.hover, value: isHovered).padding(.bottom, 5)
                HStack(spacing: 6) { Text(hit.title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary); if hit.isExplicit { ExplicitSign() } }.lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Text(caption).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                    if let source = hit.source { SourceMark(source, isLit: isHovered) }
                }
            }
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare, outset: 3)).onHover { isHovered = $0 }
        .carries { app.carried(hit) }
        .popMenu(isRow: false, light: nil) { app.menu(of: hit) }
        .accessibilityLabel("\(hit.title), \(caption)")
    }
    private var caption: String {
        switch hit { case .song(let one): one.song.artist; case .album(let one): [one.artist, one.year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "); case .artist: "Artist"; case .list(let one): one.curator }
    }
    private var playKey: some View {
        Button { app.apple.use(hit, .play) } label: {
            KeySymbol(kind: .play).fill(app.now.scheme.accentColor).frame(width: 24, height: 24).frame(width: 56, height: 56)
                .overlay(Circle().strokeBorder(app.now.scheme.accentColor, lineWidth: DS.Size.ring)).background(.black.opacity(0.45), in: Circle())
        }.buttonStyle(PressStyle(kind: .ring, shape: AnyShape(Circle()))).padding(8).transition(.opacity).tip("Play \(hit.title)").accessibilityLabel("Play \(hit.title)")
    }
}

struct AppleGrid: View {
    let hits: [CatalogHit]
    var atEnd: () -> Void = {}
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 20, alignment: .top)], alignment: .leading, spacing: 22) {
            ForEach(hits) { hit in AppleTile(hit: hit).onAppear { if hit.id == hits.last?.id { atEnd() } } }
        }
    }
}

/// One row, as many as fit and no more than six.
struct AppleShelf: View {
    let hits: [CatalogHit]
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            ForEach(hits.prefix(6)) { AppleTile(hit: $0).frame(maxWidth: 200) }
            if hits.count < 6 { Spacer(minLength: 0) }
        }
    }
}

struct AppleSection: View {
    let title: String
    var all: (() -> Void)?
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    var body: some View {
        HStack {
            Text(title).labelStyle().accessibilityAddTraits(.isHeader)
            Spacer()
            if let all { Button(action: all) { Text("See all").font(DS.Font.strong).foregroundStyle(accentText).frame(minHeight: DS.Size.touch) }.buttonStyle(PressStyle(kind: .link)).accessibilityLabel("See all \(title)") }
        }.frame(minHeight: DS.Size.touch)
    }
}

// MARK: Album, playlist, artist

private struct AppleAlbumPage: View {
    let album: CatalogAlbum
    let page: CatalogAlbumPage?
    @Environment(AppModel.self) private var app
    var body: some View {
        let shown = page?.album ?? album, songs = page?.songs ?? [], side = app.appleCover
        let source = AppleMusic.source(shown)
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(alignment: .top, spacing: DS.Space.l) {
                CatalogArt(picture: shown.picture, name: shown.title + " " + shown.artist, isLarge: true, radius: DS.Radius.panel).frame(width: side)
                    .carries { app.carried(.album(shown)) }.popMenu(isRow: false, light: .corners(DS.Radius.panel)) { app.menu(of: .album(shown)) }
                VStack(alignment: .leading, spacing: 8) {
                    AppleHead(parts: [shown.isSingle ? "Single" : "Album", shown.year.map(String.init)] + AppleHead.length(page?.songs))
                    HStack(spacing: DS.Space.s) { Text(shown.title).font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6); if shown.isExplicit { ExplicitSign() } }
                    Button { if let artist = page?.artist { app.open(.apple(.artist(artist))) } } label: { Text(shown.artist).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
                        .buttonStyle(PressStyle(kind: .link)).allowsHitTesting(page?.artist != nil)
                    Spacer(minLength: 8)
                    AppleActions(songs: songs, source: source)
                }.frame(minHeight: side)
            }
            if page != nil { AppleSongs(songs: songs, source: source, style: .numbered) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(DS.Space.l).glassPanel()
    }
}

private struct AppleListPage: View {
    let list: CatalogList
    let page: CatalogListPage?
    @Environment(AppModel.self) private var app
    @State private var showsAll = false
    @Environment(\.accentText) private var accentText
    var body: some View {
        let shown = page?.list ?? list, songs = page?.songs ?? [], source = AppleMusic.source(shown), side = app.appleCover
        VStack(alignment: .leading, spacing: DS.Space.n) {
            HStack(alignment: .top, spacing: DS.Space.l) {
                CatalogArt(picture: shown.picture, name: shown.name, isLarge: true, radius: DS.Radius.panel).frame(width: side)
                    .carries { app.carried(.list(shown)) }.popMenu(isRow: false, light: .corners(DS.Radius.panel)) { app.menu(of: .list(shown)) }
                VStack(alignment: .leading, spacing: 8) {
                    AppleHead(parts: ["Playlist"] + AppleHead.length(page?.songs))
                    Text(shown.name).font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6)
                    if !shown.curator.isEmpty { Text(shown.curator).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
                    if !shown.about.isEmpty {
                        Text(shown.about).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(showsAll ? nil : 3)
                        if !showsAll, shown.about.count > 200 { Button { showsAll = true } label: { Text("More").font(DS.Font.strong).foregroundStyle(accentText) }.buttonStyle(PressStyle(kind: .link)) }
                    }
                    Spacer(minLength: 8)
                    AppleActions(songs: songs, source: source)
                }.frame(minHeight: side)
            }.padding(.bottom, DS.Space.s)
            if page != nil { AppleSongs(songs: songs, source: source) }
        }
    }
}

private struct AppleArtistPage: View {
    let artist: CatalogArtist
    let page: CatalogArtistPage?
    @Environment(AppModel.self) private var app
    @State private var showsAll = false
    @State private var isHere = false
    var body: some View {
        let shown = page?.artist ?? artist, source = AppleMusic.source(shown)
        HStack(spacing: DS.Space.l) {
            CatalogArt(picture: shown.picture, name: shown.name, isLarge: true, isRound: true).frame(width: min(app.appleCover, 160))
            VStack(alignment: .leading, spacing: 10) {
                AppleHead(parts: ["Artist"])
                Text(shown.name).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6)
                HStack(spacing: DS.Space.s) {
                    AppleActions(songs: page?.top ?? [], source: source)
                    if isHere { ActionButton(title: "In your library") { app.open(.artist(shown.name)) } }
                }
            }
        }
        .task(id: shown.name) { isHere = await app.songs(in: .artist(shown.name))?.0.isEmpty == false }
        if let page {
            if !page.top.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    AppleSection(title: "Top songs", all: page.top.count > 5 && !showsAll ? { showsAll = true } : nil)
                    AppleSongs(songs: showsAll ? page.top : Array(page.top.prefix(5)), source: source)
                }
            }
            if !page.albums.isEmpty { AppleSection(title: "Albums"); AppleGrid(hits: page.albums.map(CatalogHit.album)) }
            if !page.singles.isEmpty { AppleSection(title: "Singles and EPs"); AppleGrid(hits: page.singles.map(CatalogHit.album)) }
        }
    }
}
