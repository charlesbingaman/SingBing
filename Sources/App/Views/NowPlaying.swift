import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

struct NowPlayingPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.player.current == nil { Nothing() } else {
            GeometryReader { space in
                switch app.settings.choices.layout {
                case .reading: reading(space.size)
                case .stage: stage(space.size)
                case .party: party(space.size)
                }
            }
        }
    }

    private func reading(_ size: CGSize) -> some View {
        let isNarrow = size.width < 900
        let side = min(DS.Size.stageCover, size.width * (isNarrow ? 0.22 : 0.26), size.height * 0.62, max(140, size.height - 215))
        return HStack(alignment: .top, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                LargeCover().frame(width: side, height: side)
                SongTitle(font: side < 360 ? DS.Font.titleCard : DS.Font.title)
                ViewThatFits(in: .vertical) { FactsView(); Color.clear.frame(height: 0) }
                Spacer(minLength: 0)
            }.frame(width: side, alignment: .leading).focusSection()
            VStack(spacing: DS.Space.l) {
                WordsCard(isSmall: isNarrow)
                if !app.now.credits.isEmpty, size.height > 560 { CreditsCard() }
            }.frame(maxWidth: .infinity).focusSection()
            if app.queueIsShown { QueueList().queueCard().focusSection().frame(width: max(isNarrow ? 300 : 340, size.width * 0.29)) }
        }
    }

    private func stage(_ size: CGSize) -> some View {
        HStack(alignment: .bottom, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                Spacer()
                LyricLine().frame(maxWidth: size.width * 0.6, alignment: .leading).allowsHitTesting(false)
                SongTitle(font: DS.Font.stage)
            }
            .shadow(color: .black.opacity(0.6), radius: 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(DS.Space.s)
            .background { InsideDoor() }
            if app.queueIsShown { QueueList().queueCard().focusSection().frame(width: max(340, size.width * 0.27)) }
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
            if app.queueIsShown { QueueList(showsHistory: false).queueCard().focusSection().frame(maxWidth: .infinity).zIndex(1) }
            VStack(spacing: DS.Space.l) {
                VisualizerCard()
                TimelineView(.everyMinute) { time in
                    Text(time.date.formatted(date: .omitted, time: .shortened)).font(DS.Font.title).foregroundStyle(DS.Ink.primary)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading).padding(.horizontal, DS.Space.l)
                }.glassPanel()
            }.frame(maxWidth: app.queueIsShown ? size.width * 0.27 : .infinity)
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
            .popMenu(isRow: false, light: .corners(DS.Radius.cover)) { app.places(of: track) }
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
    @Environment(AppModel.self) private var app
    var body: some View {
        if let track = app.player.current {
            VStack(alignment: .leading, spacing: 8) {
                Text(track.title).font(font).foregroundStyle(DS.Ink.primary).lineLimit(3).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    let artist = Text(track.artist).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                    if app.now.hasArtistPage { Button { app.perform(.goToArtist) } label: { artist }.buttonStyle(PressStyle(kind: .link)).tip("Go to \(track.artist)", shortcut: app.key(of: .goToArtist)?.symbol) } else { artist }
                    Button { app.perform(.favorite) } label: {
                        Image(systemName: app.now.isFavorite ? "heart.fill" : "heart").font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(app.now.isFavorite ? app.now.scheme.accentColor : DS.Ink.tertiary).frame(width: DS.Size.touch, height: DS.Size.touch)
                            .contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: app.now.isFavorite)
                    }.buttonStyle(PressStyle(shape: AnyShape(Circle())))
                        .tip(app.now.isFavorite ? "Remove from favorites" : "Add to favorites", shortcut: app.key(of: .favorite)?.symbol).accessibilityLabel(app.now.isFavorite ? "Remove from favorites" : "Add to favorites")
                }
            }
        }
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
    @Environment(AppModel.self) private var app

    var body: some View {
        let hasWords = app.now.lyrics?.lines.isEmpty == false
        // A song without words opens on its album.
        let tab = app.wordsTab.flatMap(Tab.init) ?? (hasWords || app.now.isLookingForLyrics ? .lyrics : .album)
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack(spacing: DS.Space.m) {
                SegmentBar(options: Tab.allCases.map { ($0, $0.title) }, selected: tab, isGlass: false, isSmall: isSmall) { app.wordsTab = $0.rawValue }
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
        .padding(DS.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glassPanel()
    }
    /// The true reason, because "no lyrics" sounds as if somebody had looked.
    private var whyNoWords: String {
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

/// Wakes up only when the next line begins.
private struct LyricsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var line: Int?
    var body: some View {
        let lyrics = app.now.lyrics
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    ForEach(Array((lyrics?.lines ?? []).enumerated()), id: \.offset) { i, one in
                        let isNow = i == line
                        Text(one.text.isEmpty ? "♪" : one.text)
                            .font(isNow ? DS.Font.lyricNow : lyrics?.isSynced == true ? DS.Font.lyric : DS.Font.by)
                            .foregroundStyle(isNow || lyrics?.isSynced != true ? DS.Ink.primary : DS.Ink.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(LineTap(start: one.start))
                            .id(i)
                    }
                    Text("Lyrics: \(lyrics?.source ?? "")").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.top, 20)
                }.padding(.vertical, 20)
            }
            .ownScrollBar(outset: DS.Space.l)
            .onChange(of: line) { old, new in
                guard let new else { return }
                // Opened in the middle of a song, it starts at the right place.
                if old == nil || isStill { return scroll.scrollTo(new, anchor: UnitPoint(x: 0, y: 0.33)) }
                withAnimation(DS.Motion.move) { scroll.scrollTo(new, anchor: UnitPoint(x: 0, y: 0.33)) }
            }
        }
        .task(id: Follow(clock: app.player.clock, track: app.now.track?.id, isVisible: app.isVisible, lines: lyrics?.lines.count ?? 0)) {
            line = app.now.line(at: app.player.position)
            while !Task.isCancelled, app.player.clock.isRunning, app.isVisible, let next = app.now.nextLineStart(after: app.player.position) {
                try? await Task.sleep(for: .seconds(max(0.02, next - app.player.position - 0.14)))
                guard !Task.isCancelled else { return }
                line = app.now.line(at: app.player.position)
            }
        }
    }
}
/// A line of timed lyrics leads to its place in the song, and shows it under the pointer.
private struct LineTap: ViewModifier {
    let start: Double?
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        if let start {
            Button { app.player.seek(to: start); app.player.play() } label: { content.multilineTextAlignment(.leading) }
                .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .link)).tip("Play from here")
        } else { content }
    }
}
private struct Follow: Equatable { var clock: SongClock; var track: TrackID?; var isVisible: Bool; var lines: Int }

/// Only the line that is sung, for the stage and the library's side panel.
struct LyricLine: View {
    var font = DS.Font.lyricNow
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var line: Int?
    var body: some View {
        let lines = app.now.lyrics?.lines ?? []
        // Not a Group: with nothing in it, its task would never start.
        ZStack(alignment: .leading) {
            if let line, lines.indices.contains(line), !lines[line].text.isEmpty {
                Text(lines[line].text).font(font).foregroundStyle(DS.Ink.primary).lineLimit(2).id(line).transition(.line(isStill: isStill))
            }
        }
        .animation(DS.Motion.swap, value: line)
        .task(id: Follow(clock: app.player.clock, track: app.now.track?.id, isVisible: app.isVisible, lines: lines.count)) {
            line = app.now.line(at: app.player.position)
            while !Task.isCancelled, app.player.clock.isRunning, app.isVisible, let next = app.now.nextLineStart(after: app.player.position) {
                try? await Task.sleep(for: .seconds(max(0.02, next - app.player.position - 0.14)))
                guard !Task.isCancelled else { return }
                line = app.now.line(at: app.player.position)
            }
        }
    }
}

private struct CreditsCard: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("Credits").labelStyle()
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 12) {
                ForEach(Array(app.now.credits.prefix(8).enumerated()), id: \.offset) { _, credit in
                    Button { app.perform(.goTo(credit.name)) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(credit.name).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                            Text(credit.role).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                        }.lineLimit(1)
                    }.buttonStyle(PressStyle(kind: .link)).tip("Show everything by \(credit.name)")
                }
            }
        }
        .padding(DS.Space.l).frame(maxWidth: .infinity, alignment: .leading).glassPanel()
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
