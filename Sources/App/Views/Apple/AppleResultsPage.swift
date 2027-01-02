import LivingColor
import Playback
import Shared
import SwiftUI

/// Everything Apple has for some words.
struct AppleResultsPage: View {
    let words: String
    private enum Part: Hashable { case top, kind(CatalogKind) }
    @Environment(AppModel.self) private var app
    @State private var part = Part.top
    /// What came after the first answer, kind by kind.
    @State private var all = CatalogFinds()
    @State private var ended: Set<CatalogKind> = []
    @State private var loading: CatalogKind?
    /// More couldn't be loaded.
    @State private var isStuck = false

    var body: some View {
        let apple: AppleMusic = app.apple, isFirst = all.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.n) {
                Text("“\(words)”").font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 7) { StreamSign(ink: DS.Ink.tertiary).accessibilityHidden(true); Text("Apple Music · Whole catalog").labelStyle() }
                // In a narrow window it moves sideways.
                ViewThatFits(in: .horizontal) { parts; ScrollView(.horizontal, showsIndicators: false) { parts } }
                if isFirst, let line = AppleLine(app, words: words) { line }
                else if isFirst, apple.state == .ready, apple.findsFor == words { AppleLine(text: "Nothing in Apple Music for “\(words)”.") }
                else if isFirst { VStack(spacing: 2) { ForEach(0..<8, id: \.self) { WaitingRow(tile: DS.Size.thumb, number: $0).frame(height: DS.Size.songRow) } } }
                else {
                    switch part { case .top: top; case .kind(let kind): list(kind) }
                    if isStuck { AppleLine(text: "Apple Music did not answer.", link: ("Try again", { if case .kind(let kind) = part { more(kind) } })) }
                    AppleFoot()
                }
            }.padding(.bottom, DS.Space.l)
        }
        .pageScrollBar().followsPicks()
        .task(id: apple.attempt) {
            guard all.isEmpty else { return }
            await apple.look(for: words)
            if apple.findsFor == words { all = apple.finds }
        }
    }

    private var parts: some View {
        SegmentBar(options: [(Part.top, "Top"), (.kind(.songs), "Songs"), (.kind(.albums), "Albums"), (.kind(.artists), "Artists"), (.kind(.lists), "Playlists")], selected: part, isGlass: false) { part = $0 }
    }
    private var source: QueueSource { QueueSource(kind: .search, name: words) }

    @ViewBuilder private var top: some View {
        if let best = all.best { best_(best) }
        if !all.songs.isEmpty {
            VStack(alignment: .leading, spacing: 4) { section("Songs", .songs, 5); AppleSongs(songs: Array(all.songs.prefix(5)), source: source) }
        }
        if !all.albums.isEmpty { section("Albums", .albums, 6); AppleShelf(hits: all.albums.map(CatalogHit.album)) }
        if !all.artists.isEmpty { section("Artists", .artists, 6); AppleShelf(hits: all.artists.map(CatalogHit.artist)) }
        if !all.lists.isEmpty { section("Playlists", .lists, 6); AppleShelf(hits: all.lists.map(CatalogHit.list)) }
    }
    private func section(_ title: String, _ kind: CatalogKind, _ most: Int) -> some View {
        AppleSection(title: title, all: all.count(kind) > most ? { part = .kind(kind) } : nil)
    }

    private func best_(_ hit: CatalogHit) -> some View {
        HStack(spacing: DS.Space.l) {
            CatalogArt(picture: hit.picture, name: hit.coverName, isLarge: true, isRound: hit.kind == .artists).frame(width: 120)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: DS.Space.s) { Text(hit.title).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.primary).lineLimit(1); if hit.isExplicit { ExplicitSign() } }
                Text((hit.kind == .songs ? "Song · " : "") + hit.detail).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                Spacer(minLength: 4)
                if case .artist = hit { ActionButton(title: "Show artist", isMain: true) { open(hit) } }
                else { ActionButton(title: "Play", symbol: "play.fill", isMain: true) { app.apple.use(hit, .play) }.disabled(!app.apple.hasSubscription) }
            }.frame(height: 120)
            Spacer(minLength: 0)
        }
        .padding(DS.Space.n).glassPanel().contentShape(Rectangle()).onTapGesture { if hit.kind != .songs { open(hit) } }
        .carries { app.carried(hit) }.popMenu(light: DS.Radius.panel) { app.menu(of: hit) }
    }
    private func open(_ hit: CatalogHit) { if let place = AppleMusic.place(hit) { app.open(.apple(place)) } }

    @ViewBuilder private func list(_ kind: CatalogKind) -> some View {
        switch kind {
        case .songs: AppleSongs(songs: all.songs, source: source) { more(kind) }
        case .albums: AppleGrid(hits: all.albums.map(CatalogHit.album)) { more(kind) }
        case .artists: AppleGrid(hits: all.artists.map(CatalogHit.artist)) { more(kind) }
        case .lists: AppleGrid(hits: all.lists.map(CatalogHit.list)) { more(kind) }
        }
        if all.count(kind) == 0 { AppleLine(text: "Nothing in Apple Music for “\(words)”.") }
        if loading == kind { WaitingRow(tile: DS.Size.thumb).frame(height: DS.Size.songRow) }
    }
    private func more(_ kind: CatalogKind) {
        guard loading == nil, !ended.contains(kind), all.count(kind) > 0 else { return }
        (loading, isStuck) = (kind, false)
        Task {
            defer { loading = nil }
            do {
                let old = all.count(kind), new = try await app.apple.more(kind, for: words, from: old)
                all.append(new)
                if all.count(kind) == old { ended.insert(kind) }
            } catch {
                // The end of a list can look like an error.
                if CatalogTrouble(error) == .notFound { ended.insert(kind) } else { isStuck = true }
            }
        }
    }
}
