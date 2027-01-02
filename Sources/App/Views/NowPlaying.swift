import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

struct NowPlayingPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // Cards can also be arranged while nothing plays.
        if app.player.current == nil, !app.cards.isEditing { Nothing() } else if app.settings.choices.layout == .reading { CardsPage().transition(.opacity) } else {
            GeometryReader { space in
                if app.settings.choices.layout == .stage { stage(space.size) } else { party(space.size) }
            }
        }
    }

    private func stage(_ size: CGSize) -> some View {
        HStack(alignment: .bottom, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                Spacer(minLength: 0)
                StageLyrics(width: size.width * DS.Words.stageWidth)
                SongTitle(font: DS.Font.stage)
            }
            .shadow(color: .black.opacity(0.6), radius: 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(DS.Space.s)
            .background { InsideDoor() }
            // Also for words without times, which the stage can't show before somebody has listened.
            .modifier(ShowsWords())
            if app.queueIsShown { Later(pictures: 1) { QueueList().queueCard() }.focusSection().frame(width: max(340, size.width * 0.27)) }
        }
    }

    private func party(_ size: CGSize) -> some View {
        let side = min(size.width * 0.34, size.height * 0.72)
        return HStack(alignment: .top, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                LargeCover().frame(width: side, height: side)
                SongTitle(font: DS.Font.title)
                Spacer(minLength: 0)
            }.frame(width: side, alignment: .leading).focusSection()
            if app.queueIsShown { Later(pictures: 1) { QueueList(showsHistory: false).queueCard() }.focusSection().frame(maxWidth: .infinity).zIndex(1) }
            VStack(spacing: DS.Space.l) {
                Later(pictures: 2) { VisualizerCard() }
                TimelineView(.everyMinute) { time in
                    Text(time.date.formatted(date: .omitted, time: .shortened)).font(DS.Font.title).foregroundStyle(DS.Ink.primary)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading).padding(.horizontal, DS.Space.l)
                }.glassPanel()
            }.frame(maxWidth: app.queueIsShown ? size.width * 0.27 : .infinity)
        }
    }
}

/// What a card shows, laid out for its size. Parts are left out in a fixed order, and no text is cut within a word.
struct CardFace: View {
    let card: Card
    let size: CardSize
    @Environment(AppModel.self) private var app
    var body: some View {
        switch card {
        case .cover: LargeCover().aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .song: SongCard(size: size)
        case .words: Later(pictures: 1) { WordsCard(isSmall: size.width < 5, hasTabs: size.width >= 4) }
        case .credits: CreditsCard(size: size)
        case .queue: Later(pictures: 2) { QueueList(showsHistory: size.height >= 4).queueCard(hasGlass: false) }.focusSection()
        case .visualizer: VisualizerCard()
        case .clock: ClockCard(showsDate: size.height > 1)
        }
    }
}

private struct SongCard: View {
    let size: CardSize
    @Environment(AppModel.self) private var app
    var body: some View {
        Group {
            if app.player.current == nil {
                Text("Nothing is playing").font(DS.Font.titleSmall).foregroundStyle(DS.Ink.tertiary)
            } else {
                VStack(alignment: .leading, spacing: DS.Space.n) {
                    SongTitle(font: size.height == 1 ? DS.Font.titleSmall : size.width < 3 ? DS.Font.titleCard : DS.Font.title, lines: size.height == 1 ? 1 : 3, isFlat: size.height == 1)
                    if size.height > 2 { ViewThatFits(in: .vertical) { FactsView(); Color.clear.frame(height: 0) } }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The time in large letters, and the day below it.
private struct ClockCard: View {
    let showsDate: Bool
    var body: some View {
        TimelineView(.everyMinute) { time in
            VStack(alignment: .leading, spacing: DS.Space.s) {
                Text(time.date.formatted(date: .omitted, time: .shortened)).font(DS.Font.stage).minimumScaleFactor(0.4).foregroundStyle(DS.Ink.primary).contentTransition(.numericText())
                if showsDate { Text(time.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(DS.Font.number).foregroundStyle(DS.Ink.secondary) }
            }.lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, DS.Space.l)
        }
    }
}

private struct Nothing: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.hasEnded {
            VStack(spacing: DS.Space.n) {
                Text("That's everything.").font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary)
                ActionButton(title: "Play again", symbol: "arrow.counterclockwise") { app.playAgain() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
        } else { start }
    }
    private var start: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("Nothing is playing").font(DS.Font.title)
            Text("Pick an album\(app.key(of: .commandSearch).map { ", or search with \($0.symbol)" } ?? "").\(app.key(of: .playPause).map { " \($0.symbol) starts a mix of everything." } ?? "")").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            ActionButton(title: "Open the library", isMain: true) { app.perform(.showLibrary) }
        }
        .foregroundStyle(DS.Ink.primary).padding(DS.Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LargeCover: View {
    @Environment(AppModel.self) private var app
    @State private var isHovered = false
    var body: some View {
        if let track = app.player.current {
            // Without its album in the library there is nowhere to go, so then it is only a picture.
            Group {
                if app.now.hasAlbumPage {
                    Button { app.perform(.goToAlbum) } label: { picture(track, isLit: isHovered) }
                        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare, shape: AnyShape(RoundedRectangle(DS.Radius.cover))))
                        .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: isHovered)
                        .tip("Go to the album", shortcut: app.key(of: .goToAlbum)?.symbol).accessibilityLabel("Go to the album")
                } else { picture(track, isLit: false) }
            }
            .popMenu(isRow: false, light: .corners(DS.Radius.cover)) { PopItem.source(MusicSource(track)); app.places(of: track) }
        } else {
            RoundedRectangle(DS.Radius.cover).fill(DS.Ink.fillFaint).overlay(Image(systemName: "music.note").font(DS.Font.title).foregroundStyle(DS.Ink.off)).accessibilityHidden(true)
        }
    }
    private func picture(_ track: Track, isLit: Bool) -> some View {
        CoverArt(cover: track.cover, name: track.coverName, size: .large, radius: DS.Radius.cover)
            .overlay(RoundedRectangle(DS.Radius.cover).strokeBorder(.white.opacity(isLit ? 0.55 : 0.1), lineWidth: isLit ? 2 : 1))
            .shadow(color: .black.opacity(0.6), radius: 30, y: 24)
    }
}

private struct SongTitle: View {
    let font: Font
    var lines = 3
    /// In a low card the heart stands beside both lines.
    var isFlat = false
    @Environment(AppModel.self) private var app
    var body: some View {
        if let track = app.player.current {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: isFlat ? 0 : 8) {
                    Text(track.title).font(font).foregroundStyle(DS.Ink.primary).lineLimit(lines).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) { artist(track); SourceMark(track, size: 16, isLit: true, isStop: true); if !isFlat { heart } }
                }
                if isFlat { heart }
            }
        }
    }
    @ViewBuilder private func artist(_ track: Track) -> some View {
        let artist = Text(track.artist).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1)
        if app.now.hasArtistPage { Button { app.perform(.goToArtist) } label: { artist }.buttonStyle(PressStyle(kind: .link)).tip("Go to \(track.artist)", shortcut: app.key(of: .goToArtist)?.symbol) } else { artist }
    }
    private var heart: some View {
        Button { app.perform(.favorite) } label: {
            Image(systemName: app.now.isFavorite ? "heart.fill" : "heart").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(app.now.isFavorite ? app.now.scheme.accentColor : DS.Ink.tertiary).frame(width: DS.Size.touch, height: DS.Size.touch)
                .contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: app.now.isFavorite)
        }.buttonStyle(PressStyle(shape: AnyShape(Circle())))
            .tip(app.now.isFavorite ? "Remove from favorites" : "Add to favorites", shortcut: app.key(of: .favorite)?.symbol).accessibilityLabel(app.now.isFavorite ? "Remove from favorites" : "Add to favorites")
    }
}

private struct FactsView: View {
    /// Where a line is full, the dot stays at its end.
    private static let dot = "\u{00A0}· "
    @Environment(AppModel.self) private var app
    var body: some View {
        if let track = app.player.current {
            VStack(alignment: .leading, spacing: 5) {
                Text([place(track), track.genre, track.year.map(String.init) ?? ""].filter { !$0.isEmpty }.joined(separator: Self.dot))
                Text(sound(track))
                Text(output)
            }
            .font(DS.Font.number).tracking(0.4).foregroundStyle(DS.Ink.secondary).lineLimit(2)
        }
    }
    private func place(_ track: Track) -> String {
        guard let number = track.number else { return "" }
        return app.now.album.count > 1 ? String(format: "%02d / %02d", number, app.now.album.count) : String(format: "%02d", number)
    }
    private func sound(_ track: Track) -> String {
        if track.access == .protected { return "Apple Music · no beat analysis" }
        var parts = [track.format]
        if let rate = track.bitRate, rate > 0 { parts.append("\(rate >= 1000 ? rate / 1000 : rate) kbps") }
        if let tempo = app.now.analysis.flatMap({ $0.beatTrust >= 0.35 ? $0.tempo : nil }) ?? track.taggedTempo { parts.append("\(Int(tempo.rounded())) BPM") }
        if let key = app.now.analysis?.key { parts.append(key + (app.now.analysis?.mode == .minor ? " minor" : app.now.analysis?.mode == .major ? " major" : "")) }
        return parts.filter { !$0.isEmpty }.joined(separator: Self.dot)
    }
    private var output: String {
        let id = app.player.output ?? app.devices.standard
        return app.devices.all.first { $0.id == id }?.name ?? "No speaker"
    }
}

/// Lyrics, album and texts, in one card with tabs.
private struct WordsCard: View {
    /// The names are saved, for the next start.
    enum Tab: String, CaseIterable { case lyrics, album, about; var title: String { rawValue.capitalized } }
    var isSmall = false
    /// A narrow card has only the lyrics.
    var hasTabs = true
    @Environment(AppModel.self) private var app

    var body: some View {
        let hasWords = app.now.lyrics?.lines.isEmpty == false
        // A song without words opens on its album.
        let tab = !hasTabs ? .lyrics : app.wordsTab.flatMap(Tab.init) ?? (hasWords || app.now.isLookingForLyrics ? .lyrics : .album)
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(spacing: DS.Space.m) {
                if !hasTabs { Text("Lyrics").labelStyle() } else {
                SegmentBar(options: Tab.allCases.map { ($0, $0.title) }, selected: tab, isGlass: false, isSmall: isSmall) { app.wordsTab = $0.rawValue }
                }
                Spacer(minLength: 0)
                Button { app.perform(.karaoke) } label: { Image(systemName: "music.microphone").font(.system(size: 20, weight: .semibold)).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.touch, height: DS.Size.touch) }
                    .buttonStyle(PressStyle(shape: AnyShape(Circle()))).tip("Karaoke", shortcut: app.key(of: .karaoke)?.symbol).accessibilityLabel("Karaoke")
            }
            switch tab {
            case .lyrics: if hasWords { LyricsView() } else { empty(whyNoWords) }
            case .album: albumList
            case .about: about
            }
        }
        .padding(DS.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    /// The true reason, because "no lyrics" sounds as if somebody had looked.
    private var whyNoWords: String {
        if app.player.current == nil { return "Play something to see its words." }
        if app.now.isLookingForLyrics { return "Looking for the lyrics…" }
        if !app.settings.choices.services.contains(.lrclib) { return "This song brings no lyrics of its own, and looking them up is switched off in Settings." }
        return app.now.lyricsAreOutOfReach ? "The lyrics service can't be reached right now." : "No lyrics for this song."
    }
    private func empty(_ text: String) -> some View { Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }

    private var albumList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(app.now.album) { track in
                    SongRow(track: track, style: .numbered) { if let at = app.now.album.firstIndex(of: track) { play(at: at) } }
                }
            }
        }.ownScrollBar(outset: DS.Space.l).picks(app.now.album) { play(at: $0) }.followsPicks()
    }
    private func play(at place: Int) {
        guard app.now.album.indices.contains(place) else { return }
        let track = app.now.album[place]
        app.play(app.now.album, from: QueueSource(kind: .album, name: track.album, key: track.albumID.value), at: place)
    }

    private var about: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                ForEach([("The album", app.now.aboutAlbum), ("The artist", app.now.aboutArtist)], id: \.0) { title, article in
                    if let article {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(title).labelStyle()
                            Text(article.text).font(DS.Font.body).lineSpacing(5).foregroundStyle(DS.Ink.primary).textSelection(.enabled)
                            if let page = article.page { Link(article.source, destination: page).font(DS.Font.small).foregroundStyle(DS.Ink.secondary) } else { Text(article.source).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) }
                        }
                    }
                }
                if app.now.aboutAlbum == nil && app.now.aboutArtist == nil {
                    Text(app.now.isLooking ? "Looking it up…" : !app.settings.choices.services.contains(.wikipedia) ? "Looking up texts is switched off in Settings." : app.now.aboutIsOutOfReach ? "Wikipedia can't be reached right now." : "Nothing found about this album or artist.").font(DS.Font.body).foregroundStyle(DS.Ink.tertiary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.ownScrollBar(outset: DS.Space.l)
    }
}

private struct CreditsCard: View {
    let size: CardSize
    @Environment(AppModel.self) private var app
    var body: some View {
        let isLow = size.height == 1
        VStack(alignment: .leading, spacing: DS.Space.n) {
            if !isLow { Text("Credits").labelStyle() }
            if app.now.credits.isEmpty {
                Text(app.player.current == nil ? "Play something to see its credits." : app.now.isLooking ? "Looking them up…" : "No credits for this song.").font(DS.Font.body).foregroundStyle(DS.Ink.tertiary).frame(maxHeight: .infinity, alignment: isLow ? .leading : .topLeading)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: size.width < 4 ? 1 : 2), alignment: .leading, spacing: 12) {
                        ForEach(Array(app.now.credits.enumerated()), id: \.offset) { _, credit in
                            Button { app.perform(.goTo(credit.name)) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(credit.name).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                                    Text(credit.role).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                                }.lineLimit(1)
                            }.buttonStyle(PressStyle(kind: .link)).tip("Show everything by \(credit.name)")
                        }
                    }
                }.ownScrollBar(outset: DS.Space.l)
            }
        }
        .padding(.horizontal, DS.Space.l).padding(.vertical, isLow ? DS.Space.n : DS.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct VisualizerCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let input = app.living(reduceMotion: isStill)
        Group {
            if let style = app.settings.choices.visualizer { Visualizer(input, style: style) { [levels = app.levels] in levels.now() } }
            else if let track = app.player.current { Color.clear.overlay { CoverArt(cover: track.cover, name: track.coverName, size: .large, radius: 0).scaledToFill().scaleEffect(1.6).blur(radius: 46, opaque: true).saturation(1.15) } }
            else { LivingBackground(input) }
        }
            .clipShape(RoundedRectangle(DS.Radius.panel)).overlay(RoundedRectangle(DS.Radius.panel).strokeBorder(DS.Ink.edge, lineWidth: 1))
            .overlay { InsideDoor() }
    }
}
