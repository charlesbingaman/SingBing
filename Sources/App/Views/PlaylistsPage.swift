import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// How the page with all playlists is sorted.
enum PlaylistsSort: String, Codable, CaseIterable {
    case name, changed, created, songs, length
    var title: String { switch self { case .name: "Name"; case .changed: "Last changed"; case .created: "Newest"; case .songs: "Most songs"; case .length: "Longest" } }
    func sorted(_ lists: [Playlist]) -> [Playlist] {
        func isBefore(_ a: Playlist, _ b: Playlist) -> Bool? {
            switch self {
            case .name: nil
            case .changed: a.changed == b.changed ? nil : a.changed > b.changed
            case .created: a.created == b.created ? nil : a.created > b.created
            case .songs: a.trackCount == b.trackCount ? nil : a.trackCount > b.trackCount
            case .length: a.seconds == b.seconds ? nil : a.seconds > b.seconds
            }
        }
        return lists.sorted { isBefore($0, $1) ?? ($0.name.localizedStandardCompare($1.name) == .orderedAscending) }
    }
}

/// Beside the word Playlists: how they are sorted and drawn, and a new one.
struct PlaylistsOptions: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        if !app.browser.playlists.isEmpty {
            PopUpButton(title: "Sort by", options: PlaylistsSort.allCases.map { ($0, $0.title) }, selected: app.browser.listSort) { app.browser.listSort = $0 }.fixedSize().tip("Sort your playlists")
            SegmentBar(options: [(AlbumView.grid, "Grid"), (.list, "List")], selected: app.settings.choices.albumView, isGlass: false, isSmall: true) { app.settings.choices.albumView = $0 }
            // Where there is little room, the page keeps its name, and the plus is in the side menu.
            if !app.isNarrow { NewPlaylistButton() }
        }
    }
}
struct NewPlaylistButton: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ActionButton(title: "New playlist", short: app.roomWidth < 1300 ? "New" : nil, symbol: "plus", help: "New playlist of your own songs") { app.perform(.newPlaylist) }
    }
}

/// All playlists: the person's own first, then those of Apple Music. It looks and works like the page with all albums.
struct PlaylistsPage: View {
    @Environment(AppModel.self) private var app
    @State private var pinched: Double?
    var body: some View {
        let all = app.browser.listSort.sorted(app.browser.playlists), isGrid = app.settings.choices.albumView == .grid
        let groups = [all.filter { !$0.isAppleMusic }, all.filter(\.isAppleMusic)].filter { !$0.isEmpty }
        if all.isEmpty { NoPlaylists() } else {
            ScrollView {
                Group {
                    if isGrid {
                        let width = app.settings.choices.tileWidth
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: AlbumGrid.gap, alignment: .top)], alignment: .leading, spacing: 22) {
                            sections(groups) { PlaylistTile(list: $0) }
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 2) { sections(groups) { PlaylistLine(list: $0) } }.padding(.horizontal, rowInset)
                    }
                }.padding(.bottom, DS.Space.l).insideRoom()
            }
            .pageScrollBar()
            .walks(groups, least: isGrid ? app.settings.choices.tileWidth : nil, gap: AlbumGrid.gap) { .playlist($0.id) }
            .keepsPlace([app.settings.choices.albumView.rawValue, app.browser.listSort.rawValue].joined(separator: " "))
            .withRoom()
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                if pinched == nil { pinched = app.settings.choices.tileWidth }
                app.settings.choices.tileWidth = min(max((pinched ?? 160) * value.magnification, 110), 280)
            }.onEnded { _ in pinched = nil })
        }
    }
    @ViewBuilder private func sections(_ groups: [[Playlist]], @ViewBuilder _ one: @escaping (Playlist) -> some View) -> some View {
        ForEach(groups, id: \.first?.isAppleMusic) { lists in
            Section {
                ForEach(lists) { one($0) }
            } header: {
                let isApple = lists.first?.isAppleMusic == true
                Text("\(isApple ? "From Apple Music" : "Your playlists") · \(lists.count.formatted())").labelStyle().frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, isApple && groups.count > 1 ? DS.Space.n : 0).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            }
        }
    }
}

/// Four covers of its songs, one if there are fewer, or a made-up one.
private struct PlaylistArt: View {
    let list: Playlist
    var size = CoverStore.Size.card
    var radius = DS.Radius.thumb
    @Environment(AppModel.self) private var app
    var body: some View {
        Group {
            if list.covers.count >= 4 {
                VStack(spacing: 0) {
                    ForEach([0, 2], id: \.self) { row in
                        HStack(spacing: 0) { ForEach([row, row + 1], id: \.self) { CoverArt(cover: list.covers[$0], name: list.name, size: size, radius: 0) } }
                    }
                }.clipShape(RoundedRectangle(radius))
            } else { CoverArt(cover: list.covers.first, name: list.name, size: size, radius: radius) }
        }
        .aspectRatio(1, contentMode: .fit)
        // Only for what is on the screen.
        .task(id: list.trackCount) { await app.lookForCovers(of: list) }
        .accessibilityHidden(true)
    }
}

private struct PlaylistTile: View {
    let list: Playlist
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isHovered = false
    @State private var isTarget = false
    var body: some View {
        let isRinged = app.tiles.cursor == .playlist(list.id), isUp = isHovered || isRinged || isTarget
        Button { app.open(.playlist(list.id)) } label: {
            VStack(alignment: .leading, spacing: 3) {
                PlaylistArt(list: list, radius: DS.Radius.tile)
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(.white.opacity(0.1), lineWidth: 1)).overlay(MenuLight(shape: .corners(DS.Radius.tile)))
                    .overlay { if isRinged || isTarget { RoundedRectangle(DS.Radius.tile + 3).stroke(isTarget ? scheme.accentColor : .white, lineWidth: 2).padding(-3) } }
                    .overlay(alignment: .bottomTrailing) {
                        if isHovered, list.trackCount > 0 {
                            Button { app.use(list) { app.play($0, from: $1) } } label: {
                                KeySymbol(kind: .play).fill(scheme.accentColor).frame(width: 24, height: 24).frame(width: 56, height: 56)
                                    .overlay(Circle().strokeBorder(scheme.accentColor, lineWidth: DS.Size.ring)).background(.black.opacity(0.45), in: Circle())
                            }.buttonStyle(PressStyle(kind: .ring, shape: AnyShape(Circle()))).padding(8).transition(.opacity).tip("Play \(list.name)").accessibilityLabel("Play \(list.name)")
                        }
                    }
                    .shadow(color: .black.opacity(isUp ? 0.5 : 0), radius: 14, y: 12)
                    .scaleEffect(isUp && !isStill ? 1.03 : 1)
                    .animation(DS.Motion.hover, value: isUp)
                    .padding(.bottom, 5)
                Text(list.name).wholeName(list.name, DS.Font.strong).foregroundStyle(DS.Ink.primary)
                Text(list.songsText).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1)
            }
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare, outset: 3)).onHover { isHovered = $0 }
        .modifier(PlaylistHandling(list: list, isRow: false, isTarget: $isTarget))
        .accessibilityLabel("\(list.name), \(list.songsText)").accessibilityAddTraits(isRinged ? .isSelected : [])
    }
}

private struct PlaylistLine: View {
    let list: Playlist
    @Environment(AppModel.self) private var app
    @State private var isTarget = false
    var body: some View {
        let isRinged = app.tiles.cursor == .playlist(list.id)
        Button { app.open(.playlist(list.id)) } label: {
            HStack(spacing: 14) {
                PlaylistArt(list: list, size: .row).frame(width: DS.Size.thumb)
                Text(list.name).font(DS.Font.row).lineLimit(1)
                Spacer()
                if isTarget { Image(systemName: "plus").font(DS.Font.strong).foregroundStyle(app.now.scheme.accentColor) }
                Text(list.songsText).foregroundStyle(DS.Ink.secondary)
                Text(lengthText(list.seconds)).foregroundStyle(DS.Ink.secondary).frame(width: 90, alignment: .trailing)
            }.font(DS.Font.number).foregroundStyle(DS.Ink.primary).padding(.horizontal, 10).frame(height: app.settings.choices.largeRows ? 76 : 66)
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isRinged || isTarget)).ringed(isRinged)
        .modifier(PlaylistHandling(list: list, isRow: true, isTarget: $isTarget))
        .accessibilityLabel("\(list.name), \(list.songsText), \(lengthText(list.seconds))")
    }
}

/// A playlist can be carried to the queue, has a menu, and takes songs if it is the person's own.
private struct PlaylistHandling: ViewModifier {
    let list: Playlist
    let isRow: Bool
    @Binding var isTarget: Bool
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content
            .carries { Carry.Item(title: list.name, detail: list.songsText, cover: list.covers.first, coverName: list.name, count: list.trackCount) { await app.songs(in: .playlist(list.id))?.0 ?? [] } }
            .popMenu(isRow: isRow, light: isRow ? .corners(DS.Radius.row) : nil) { app.menu(of: list) }
            .takesSongs($isTarget, accepts: !list.isAppleMusic) { songs in app.add(songs.map(\.id), to: list) }
    }
}

extension Playlist {
    var songsText: String { "\(trackCount.formatted()) \(trackCount == 1 ? "song" : "songs")" }
}

extension AppModel {
    func use(_ list: Playlist, _ use: @escaping ([Track], QueueSource) -> Void) { Task { if let (songs, source) = await songs(in: .playlist(list.id)) { use(songs, source) } } }
    /// The same wherever a playlist stands.
    @PopItems func menu(of list: Playlist) -> [PopItem] {
        PopItem("Play") { self.use(list) { self.play($0, from: $1) } }
        PopItem("Shuffle") { self.use(list) { self.shuffle($0, from: $1) } }
        PopItem("Add to Up Next") { self.use(list) { songs, _ in self.playNext(songs) } }
        PopItem("Add to Queue") { self.use(list) { songs, _ in self.playLast(songs) } }
        PopItem.divider
        if list.isAppleMusic {
            PopItem("New Playlist from My Songs in It…") { self.use(list) { songs, _ in self.startPlaylist(with: songs.map(\.id)) } }
            PopItem("Import Playlists…") { self.perform(.importPlaylists) }
            PopItem("Remove from SingBing", isDestructive: true) { self.delete(list) }
        } else {
            PopItem("Rename…") { self.show(.rename(list)) }
            PopItem("Delete Playlist", isDestructive: true) { self.delete(list) }
        }
    }
    /// As many as its picture needs, one album after the other.
    func lookForCovers(of list: Playlist) async {
        guard list.isAppleMusic, list.covers.count < 4, list.trackCount > 0, AppleCatalog.isAllowed, let entries = try? await library.entries(of: list.id) else { return }
        var albums = Set<AlbumID>()
        for song in entries.lazy.map(\.track) where song.isStream && song.cover == nil && albums.count < 4 - list.covers.count && albums.insert(song.albumID).inserted {
            await lookForCover(of: song)
            if Task.isCancelled { return }
        }
    }
}
