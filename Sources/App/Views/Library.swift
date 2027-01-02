import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// The side menu, what is open, and the queue.
struct LibraryPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        GeometryReader { space in
            let isNarrow = space.size.width < 1000
            HStack(alignment: .top, spacing: isNarrow ? DS.Space.n : DS.Space.l) {
                SideMenu().frame(width: isNarrow ? 196 : DS.Size.rail)
                VStack(alignment: .leading, spacing: DS.Space.n) {
                    if app.page == .playlists, app.browser.openPlaylist == nil { NoPlaylists() } else { Crumbs(); ContentView() }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                if app.queueIsShown { SidePanel().frame(width: isNarrow ? 280 : min(DS.Size.queue, max(320, space.size.width * 0.27))) }
            }
        }
    }
}

private struct SideMenu: View {
    @Environment(AppModel.self) private var app
    /// The playlist under songs that are being dragged, and whether they are over the heading, for a new one.
    @State private var target: PlaylistID?
    @State private var isNewTarget = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Button { app.perform(.commandSearch) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold))
                        Text("Search"); Spacer(); Text("⌘K").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
                    }
                    .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).padding(.horizontal, 14).frame(height: 46)
                    .background(DS.Ink.fill, in: RoundedRectangle(DS.Radius.row))
                }.buttonStyle(PressStyle()).padding(.bottom, 10)
                // Without Apple Music downloads there is nothing to choose.
                if app.index.protected > 0 || app.settings.choices.origin != .all { OriginBar().padding(.bottom, 10) }
                ForEach(LibrarySection.main, id: \.self) { item($0.title, .section($0)) }
                HStack {
                    Text("Playlists").labelStyle()
                    Spacer()
                    Button { app.perform(.newPlaylist) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(DS.Ink.secondary).frame(width: DS.Size.touch, height: 36) }
                        .buttonStyle(PressStyle()).help("New playlist (⌘N)").accessibilityLabel("New playlist")
                        .contextMenu { Button("New Playlist…") { app.perform(.newPlaylist) }; Button("Import Playlists…") { app.perform(.importPlaylists) } }
                }
                .padding(.leading, 14)
                .background(RoundedRectangle(DS.Radius.row).fill(isNewTarget ? DS.Ink.fillStrong : .clear))
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { words, _ in app.startPlaylist(with: words.flatMap(SongDrag.read)) } isTargeted: { isNewTarget = $0 }
                .padding(.top, 12)
                ForEach(app.browser.playlists.filter { !$0.isAppleMusic }, content: playlist)
                let theirs = app.browser.playlists.filter(\.isAppleMusic)
                if !theirs.isEmpty {
                    Text("From Apple Music").labelStyle().padding(.leading, 14).padding(.top, 20).padding(.bottom, 8)
                    ForEach(theirs, content: playlist)
                }
                Text("Shelves").labelStyle().padding(.leading, 14).padding(.top, 20).padding(.bottom, 8)
                item(LibrarySection.favorites.title, .section(.favorites))
                if app.index.protected > 0, app.settings.choices.origin != .local { item(LibrarySection.appleMusic.title, .section(.appleMusic), app.index.protected) }
                let toReview = app.index.needsReview(app.settings.choices.origin)
                if toReview > 0 { item(LibrarySection.needsReview.title, .section(.needsReview), toReview) }
            }.padding(DS.Space.m)
        }
        .scrollIndicators(.never).glassPanel()
    }
    private func playlist(_ list: Playlist) -> some View {
        func with(_ use: @escaping ([Track], QueueSource) -> Void) { Task { if let (songs, source) = await app.songs(in: .playlist(list.id)) { use(songs, source) } } }
        return item(list.name, .playlist(list.id))
            .overlay { if target == list.id { RoundedRectangle(DS.Radius.row).strokeBorder(DS.Ink.primary, lineWidth: 2).allowsHitTesting(false) } }
            .contextMenu {
                Button("Play") { with { app.play($0, from: $1) } }
                Button("Add to Up Next") { with { songs, _ in app.playNext(songs) } }
                Button("Add to Queue") { with { songs, _ in app.playLast(songs) } }
                Divider()
                if list.isAppleMusic {
                    Button("New Playlist from My Songs in It…") { with { songs, _ in app.startPlaylist(with: songs.map(\.id)) } }
                    Button("Update from Apple Music…") { app.perform(.importPlaylists) }
                    Button("Remove from SingBing", role: .destructive) { app.delete(list) }
                } else {
                    Button("Rename…") { app.panel = .rename(list) }
                    Button("Delete Playlist", role: .destructive) { app.delete(list) }
                }
            }
            // Also on those of Apple Music, to say why it can't be.
            .dropDestination(for: String.self) { words, _ in app.add(words.flatMap(SongDrag.read), to: list) } isTargeted: { isOver in
                if isOver, !list.isAppleMusic { target = list.id } else if target == list.id { target = nil }
            }
    }
    private func item(_ title: String, _ place: Place, _ count: Int? = nil) -> some View {
        // The Playlists page without a playlist shows no place of the library.
        let isOpen = app.browser.path.first == place && !(app.page == .playlists && app.browser.openPlaylist == nil)
        return Button { app.open(place) } label: {
            HStack {
                Text(title).font(isOpen ? DS.Font.row : DS.Font.body).lineLimit(1)
                Spacer(minLength: 4)
                if let count { Text(count.formatted()).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
            }
            .foregroundStyle(DS.Ink.primary).padding(.horizontal, 14).frame(height: DS.Size.touch)
            .background(RoundedRectangle(DS.Radius.row).fill(isOpen ? DS.Ink.fillStrong : .clear))
        }.buttonStyle(PressStyle(depth: 0.98)).accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// Both, only one's own files, or only Apple Music downloads.
private struct OriginBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // The narrow menu of a small window has room for one word.
        ViewThatFits(in: .horizontal) { bar("Apple Music"); bar("Apple") }
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(DS.Ink.fill))
            .accessibilityElement(children: .contain).accessibilityLabel("Music to show")
    }
    private func bar(_ apple: String) -> some View {
        HStack(spacing: 0) {
            key("All", .showAllMusic); key("Local", .showLocalOnly); key(apple, .showAppleMusicOnly)
        }.padding(.horizontal, 3)
    }
    private func key(_ title: String, _ command: AppCommand) -> some View {
        let isOn = app.commandContext.isActive(command)
        return Button { app.perform(command) } label: {
            Text(title).font(DS.Font.small).fontWeight(isOn ? .semibold : .regular).lineLimit(1).fixedSize()
                .foregroundStyle(isOn ? DS.Ink.primary : DS.Ink.secondary)
                .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: DS.Size.touch - 6)
                .background(Capsule().fill(isOn ? DS.Ink.fillStrong : .clear))
                .padding(.vertical, 3)
        }
        .buttonStyle(PressStyle(depth: 0.97)).help(command.title)
        .accessibilityLabel(command.title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension AppModel {
    func delete(_ list: Playlist) {
        if browser.place == .playlist(list.id) { browser.open(browser.playlists.first { $0.id != list.id }.map { .playlist($0.id) } ?? .section(.albums)) }
        changePlaylist { try await $0.delete(list.id) }
        say("\(list.isAppleMusic ? "Removed" : "Deleted") \(list.name). ⌘Z brings it back.")
    }
}

/// Where we are, the way back, and how the list is shown.
private struct Crumbs: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let browser = app.browser
        HStack(spacing: 8) {
            if browser.path.count > 1 || !browser.ahead.isEmpty {
                arrow("chevron.left", "Back", browser.path.count > 1) { browser.back() }
                arrow("chevron.right", "Forward", !browser.ahead.isEmpty) { browser.forward() }
            }
            ForEach(Array(browser.path.enumerated()), id: \.offset) { i, place in
                if i > 0 { Text("›").foregroundStyle(DS.Ink.tertiary) }
                let isLast = i == browser.path.count - 1
                Button { browser.back(to: i) } label: { Text(name(place)).font(isLast ? DS.Font.row : DS.Font.body).foregroundStyle(isLast ? DS.Ink.primary : DS.Ink.secondary).lineLimit(1).frame(minHeight: DS.Size.touch) }
                    .buttonStyle(PressStyle(kind: .link)).allowsHitTesting(!isLast)
            }
            Spacer()
            options
        }.frame(height: DS.Size.touch)
    }
    private func arrow(_ symbol: String, _ name: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(DS.Ink.primary).frame(width: 36, height: DS.Size.touch) }
            .buttonStyle(PressStyle()).disabled(!isOn).help(name).accessibilityLabel(name)
    }
    @ViewBuilder private var options: some View {
        @Bindable var browser = app.browser
        switch app.browser.content {
        case .songs:
            Picker("Sort by", selection: $browser.sort) { ForEach(TrackSort.allCases, id: \.self) { Text($0 == .lastPlayed ? "Last played" : $0.rawValue.capitalized).tag($0) } }.labelsHidden().fixedSize()
            arrow(app.browser.isDescending ? "arrow.down" : "arrow.up", "Turn the order around", true) { browser.isDescending.toggle() }
        case .albums:
            if app.browser.place == .section(.albums) {
                Picker("Sort by", selection: $browser.albumSort) { ForEach(AlbumSort.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }.labelsHidden().fixedSize()
            }
            SegmentBar(options: [(AlbumView.grid, "Grid"), (.list, "List")], selected: app.settings.choices.albumView, isGlass: false, isSmall: true) { app.settings.choices.albumView = $0 }
        case .playlist(let list, _): PlaylistOptions(list: list)
        default: EmptyView()
        }
    }
    private func name(_ place: Place) -> String {
        switch place {
        case .section(let section): section.title
        case .artist(let name), .genre(let name), .composer(let name): name
        case .album(let id): if case .album(let album, _, _, _) = app.browser.content, album.id == id { album.title } else { "Album" }
        case .playlist(let id): app.browser.playlists.first { $0.id == id }?.name ?? "Playlist"
        }
    }
}

private struct ContentView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Group {
            switch app.browser.content {
            case .empty: blank
            case .headings(let all, let section): if all.isEmpty { blank } else { Headings(all: all, section: section) }
            case .albums(let all): if all.isEmpty { blank } else { Albums(all: all) }
            case .songs(let all, let source): if all.isEmpty { blank } else { Songs(all: all, source: source) }
            case .group(let title, let kind, let albums, let songs): Group_(title: title, kind: kind, albums: albums, songs: songs)
            case .album(let album, let songs, let more, let moreTitle): AlbumPage(album: album, songs: songs, more: more, moreTitle: moreTitle)
            case .playlist(let list, let entries): PlaylistPage(list: list, entries: entries)
            }
        }
        // Each place starts at its top.
        .id(app.browser.shown)
    }
    private var blank: some View {
        let isFavorites = app.browser.place == .section(.favorites), origin = app.browser.origin
        let (title, text) = if app.reading != nil { ("Reading your music…", "Songs appear here as soon as SingBing finds them in your music folder.") }
            else if origin != .all { (origin == .local ? "No local files here" : "No Apple Music downloads here", "Choose All in the side menu to see the rest of your music.") }
            else if isFavorites { ("No favorites yet", "Press F while a song plays to keep it here.") }
            else { ("Nothing here yet", "Songs appear here as soon as SingBing finds them in your music folder.") }
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(DS.Font.titleSmall)
            Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
        }.foregroundStyle(DS.Ink.primary).padding(DS.Space.l)
    }
}

// MARK: Tiles

private struct Albums: View {
    let all: [Album]
    @Environment(AppModel.self) private var app
    @State private var pinched: Double?
    var body: some View {
        ScrollView {
            if app.settings.choices.albumView == .grid {
                AlbumGrid(all: all).padding(.bottom, DS.Space.l)
            } else {
                LazyVStack(spacing: 2) { ForEach(all) { AlbumRow(album: $0) } }.padding(.bottom, DS.Space.l)
            }
        }
        .scrollIndicators(.automatic)
        // A pinch changes how many fit in a row.
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            if pinched == nil { pinched = app.settings.choices.tileWidth }
            app.settings.choices.tileWidth = min(max((pinched ?? 160) * value.magnification, 110), 280)
        }.onEnded { _ in pinched = nil })
    }
}

private struct AlbumGrid: View {
    let all: [Album]
    @Environment(AppModel.self) private var app
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: app.settings.choices.tileWidth, maximum: app.settings.choices.tileWidth * 1.5), spacing: 20, alignment: .top)], alignment: .leading, spacing: 22) {
            ForEach(all) { AlbumTile(album: $0) }
        }
    }
}

private struct AlbumTile: View {
    let album: Album
    @Environment(AppModel.self) private var app
    @State private var isHovered = false
    var body: some View {
        Button { app.open(.album(album.id)) } label: {
            VStack(alignment: .leading, spacing: 3) {
                CoverArt(cover: album.cover, name: album.coverName, radius: DS.Radius.tile).looksForCover(of: album.id, hasCover: album.cover != nil)
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(.white.opacity(isHovered ? 0.45 : 0.1), lineWidth: 1))
                    .overlay(alignment: .bottomTrailing) {
                        if isHovered {
                            Button { play() } label: {
                                KeySymbol(kind: .play).fill(.white).frame(width: 20, height: 20).frame(width: DS.Size.touch, height: DS.Size.touch).background(.black.opacity(0.72), in: Circle())
                            }.buttonStyle(PressStyle(shape: AnyShape(Circle()))).padding(8).help("Play \(album.title)").accessibilityLabel("Play \(album.title)")
                        }
                    }
                    .padding(.bottom, 5)
                Text(album.title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1)
                Text(album.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1)
            }
        }
        .buttonStyle(PressStyle(depth: 0.97, outset: 8)).onHover { isHovered = $0 }
        .contextMenu { AlbumMenu(album: album) }
        .accessibilityLabel("\(album.title), \(album.artist)")
    }
    private func play() { Task { if let (songs, source) = await app.songs(in: .album(album.id), origin: app.settings.choices.origin) { app.play(songs, from: source) } } }
}

private struct AlbumRow: View {
    let album: Album
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.open(.album(album.id)) } label: {
            HStack(spacing: 14) {
                CoverArt(cover: album.cover, name: album.coverName, size: .row).frame(width: DS.Size.thumb)
                VStack(alignment: .leading, spacing: 1) { Text(album.title).font(DS.Font.row); Text(album.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary) }.lineLimit(1)
                Spacer()
                Text(album.year.map(String.init) ?? "").frame(width: 60, alignment: .trailing)
                Text("\(album.trackCount)").frame(width: 50, alignment: .trailing)
            }.font(DS.Font.number).foregroundStyle(DS.Ink.primary).padding(.horizontal, 10).frame(height: app.settings.choices.largeRows ? 76 : 66)
        }.buttonStyle(PressStyle(depth: 0.99)).contextMenu { AlbumMenu(album: album) }
    }
}

private struct AlbumMenu: View {
    let album: Album
    @Environment(AppModel.self) private var app
    var body: some View {
        Button("Play") { with { app.play($0, from: $1) } }
        Button("Shuffle") { with { app.shuffle($0, from: $1) } }
        Button("Add to Up Next") { with { songs, _ in app.playNext(songs) } }
        Button("Add to Queue") { with { songs, _ in app.playLast(songs) } }
        Divider()
        Button("Add to Playlist…") { with { songs, _ in app.pickPlaylist(for: songs.map(\.id)) } }
        Button("Go to Artist") { app.open(.artist(album.artist)) }
    }
    private func with(_ use: @escaping ([Track], QueueSource) -> Void) { Task { if let (songs, source) = await app.songs(in: .album(album.id), origin: app.settings.choices.origin) { use(songs, source) } } }
}

/// Artists, genres or composers.
private struct Headings: View {
    let all: [Heading]
    let section: LibrarySection
    @Environment(AppModel.self) private var app
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 6) {
                ForEach(all) { one in
                    Button { app.open(place(one)) } label: {
                        HStack(spacing: 14) {
                            CoverArt(cover: one.cover, name: one.name, size: .row).frame(width: DS.Size.thumb)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(one.name).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                                Text("\(one.albumCount) \(one.albumCount == 1 ? "album" : "albums") · \(one.trackCount) \(one.trackCount == 1 ? "song" : "songs")").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                            }.lineLimit(1)
                            Spacer(minLength: 0)
                        }.padding(8)
                    }
                    .buttonStyle(PressStyle(depth: 0.98))
                    .contextMenu {
                        Button("Play") { with(one) { app.play($0, from: $1) } }
                        Button("Shuffle") { with(one) { app.shuffle($0, from: $1) } }
                        Button("Add to Queue") { with(one) { songs, _ in app.playLast(songs) } }
                    }
                }
            }.padding(.bottom, DS.Space.l)
        }
    }
    private func place(_ one: Heading) -> Place { switch section { case .genres: .genre(one.name); case .composers: .composer(one.name); default: .artist(one.name) } }
    private func with(_ one: Heading, _ use: @escaping ([Track], QueueSource) -> Void) { Task { if let (songs, source) = await app.songs(in: place(one), origin: app.settings.choices.origin) { use(songs, source) } } }
}

// MARK: Pages

/// Play, Shuffle and both ways into the queue for a list of songs. Each says in the button what came of it.
struct Actions: View {
    let songs: [Track]
    let source: QueueSource
    @Environment(AppModel.self) private var app
    var body: some View {
        let queue = app.player.queue, isHere = queue.source == source && queue.current?.isAdded == false
        let isPlaying = isHere && app.player.isPlaying, isShuffled = isHere && queue.shuffle != .off
        func row(isShort: Bool) -> some View { HStack(spacing: isShort ? 8 : 10) {
            ActionButton(title: isPlaying ? "Pause" : "Play", symbol: isPlaying ? "pause.fill" : "play.fill", isMain: true, help: isPlaying ? "Pause" : isHere ? "Go on playing" : "Play from the start") {
                if isHere { app.player.togglePlay() } else { app.play(songs, from: source) }
            }
            ActionButton(title: "Shuffle", symbol: "shuffle", isOn: isShuffled, help: "Play in a random order") { app.shuffle(songs, from: source) }
            ActionButton(title: "Add to Up Next", short: isShort ? "Up Next" : nil, symbol: isShort ? "plus" : nil, done: "Added", help: "Plays right after this song") { app.playNext(songs) }
            ActionButton(title: "Add to Queue", short: isShort ? "Queue" : nil, symbol: isShort ? "plus" : nil, done: "Added", help: "Plays after everything else") { app.playLast(songs) }
        } }
        // In a small window the words get shorter. In the smallest one the row moves sideways.
        return ViewThatFits(in: .horizontal) {
            row(isShort: false)
            row(isShort: true)
            ScrollView(.horizontal) { row(isShort: true).padding(4) }.padding(-4).scrollIndicators(.never)
        }.disabled(songs.isEmpty)
    }
}

private struct AlbumPage: View {
    let album: Album, songs: [Track], more: [Album], moreTitle: String
    @Environment(AppModel.self) private var app
    private var source: QueueSource { QueueSource(kind: .album, name: album.title, key: album.id.value) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    HStack(alignment: .top, spacing: DS.Space.l) {
                        CoverArt(cover: album.cover, name: album.coverName, radius: DS.Radius.panel).looksForCover(of: album.id, hasCover: album.cover != nil).frame(width: app.windowSize.width < 1300 ? 130 : 190)
                            .contextMenu { AlbumMenu(album: album) }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(["Album", album.year.map(String.init), "\(songs.count) \(songs.count == 1 ? "song" : "songs")", "\(Int(songs.reduce(0) { $0 + $1.seconds } / 60)) min"].compactMap { $0 }.joined(separator: " · ")).labelStyle()
                            Text(album.title.isEmpty ? "No album" : album.title).font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6)
                            Button { app.open(.artist(album.artist)) } label: { Text(album.artist).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1) }.buttonStyle(PressStyle(kind: .link)).help("Go to \(album.artist)")
                            Spacer(minLength: 8)
                            Actions(songs: songs, source: source)
                        }.frame(minHeight: app.windowSize.width < 1300 ? 130 : 190)
                    }
                    TwoColumns(songs: songs) { app.play(songs, from: source, at: $0) }.picks(songs) { app.play(songs, from: source, at: $0) }
                }
                .padding(DS.Space.l).glassPanel()
                if !more.isEmpty {
                    Text(moreTitle).labelStyle()
                    AlbumGrid(all: Array(more.prefix(18)))
                }
            }.padding(.bottom, DS.Space.l)
        }.scrollIndicators(.automatic).followsPicks()
    }
}

/// Down the first column, then the second, as on a record's sleeve.
private struct TwoColumns: View {
    let songs: [Track]
    let play: (Int) -> Void
    @State private var width = 0.0
    var body: some View {
        let half = width > 640 && songs.count > 3 ? (songs.count + 1) / 2 : songs.count
        HStack(alignment: .top, spacing: 20) {
            ForEach(half == songs.count ? [0] : [0, half], id: \.self) { start in
                LazyVStack(spacing: 2) {
                    ForEach(Array(songs.enumerated().dropFirst(start).prefix(half)), id: \.element.id) { i, track in
                        SongRow(track: track, style: .numbered) { play(i) }
                    }
                }
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }
}

private struct Group_: View {
    let title: String, kind: LibrarySection, albums: [Album], songs: [Track]
    @Environment(AppModel.self) private var app
    var body: some View {
        let source = QueueSource(kind: kind == .genres ? .genre : kind == .composers ? .composer : .artist, name: title)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Space.n) {
                Text(title).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6)
                Actions(songs: songs, source: source)
                if !albums.isEmpty { Text("Albums").labelStyle().padding(.top, 10); AlbumGrid(all: albums) }
                Text("Songs").labelStyle().padding(.top, 10)
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, track in SongRow(track: track, style: .cover) { app.play(songs, from: source, at: i) } }
            }.padding(.bottom, DS.Space.l)
        }.picks(songs) { app.play(songs, from: source, at: $0) }.followsPicks()
    }
}

private struct Songs: View {
    let all: [Track]
    let source: QueueSource
    @Environment(AppModel.self) private var app
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(all.enumerated()), id: \.element.id) { i, track in SongRow(track: track, style: .wide) { app.play(all, from: source, at: i) } }
            }.padding(.bottom, DS.Space.l)
        }.picks(all) { app.play(all, from: source, at: $0) }.followsPicks()
    }
}

// MARK: Songs

extension View {
    /// Lets the keyboard and the mouse select in this list of songs.
    func picks(_ songs: [Track], start: @escaping (Int) -> Void) -> some View { modifier(Picking(songs: songs, start: start)) }
    /// Scrolls along with the arrow keys.
    func followsPicks() -> some View { modifier(PickFollower()) }
}
private struct Picking: ViewModifier {
    let songs: [Track]
    let start: (Int) -> Void
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content.onAppear { app.picks.offer(songs, start: start) }.onDisappear { app.picks.withdraw(songs) }
            .onChange(of: songs) { _, new in app.picks.offer(new, start: start) }
    }
}
private struct PickFollower: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        ScrollViewReader { reader in content.onChange(of: app.picks.cursor) { _, id in if let id { reader.scrollTo(id) } } }
    }
}

/// A song in any list. A click plays it and the rest of the list follows.
struct SongRow: View {
    enum Style { case numbered, cover, wide }
    let track: Track
    let style: Style
    var remove: (() -> Void)?
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        let isNow = app.player.queue.current?.track == track.id, isPicked = app.picks.ids.contains(track.id)
        Button {
            // With Command or Shift a click only selects.
            let keys = NSApp.currentEvent?.modifierFlags ?? []
            if keys.contains(.shift) { app.picks.extend(to: track.id) } else if keys.contains(.command) { app.picks.toggle(track.id) } else { app.picks.clear(); play() }
        } label: {
            HStack(spacing: 14) {
                if style == .numbered {
                    Group {
                        if isHovered, track.canPlay { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) } else if isNow { bars } else { Text(track.number.map(String.init) ?? "·") }
                    }.font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 28, alignment: .leading)
                } else {
                    CoverArt(cover: track.cover, name: track.coverName, size: .row).frame(width: DS.Size.thumb).overlay { if isNow { RoundedRectangle(DS.Radius.thumb).fill(.black.opacity(0.5)).overlay(bars) } }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(DS.Font.row).foregroundStyle(isNow ? scheme.accentColor : DS.Ink.primary)
                    if style != .numbered || track.artist != track.shownAlbumArtist { Text(track.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary) }
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if style == .wide, app.windowSize.width > 1300 { Text(track.album).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                if track.access == .protected {
                    Text("Apple Music").font(.system(size: 10, weight: .semibold, design: .monospaced)).textCase(.uppercase).foregroundStyle(DS.Ink.tertiary).padding(.horizontal, 7).padding(.vertical, 3).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.line)).fixedSize().help("An Apple Music song. Apple's own player streams it.")
                } else if track.access == .unsupported { Image(systemName: "nosign").foregroundStyle(DS.Ink.tertiary).help("The Mac can't play this format") }
                Text(clockText(track.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }
            .opacity(track.canPlay ? 1 : 0.5)
            .padding(.horizontal, 10)
            .frame(height: (style == .numbered ? 50 : 62) + (app.settings.choices.largeRows ? 10 : 0))
            .background(RoundedRectangle(DS.Radius.row).fill(isPicked ? DS.Ink.fillStrong : isNow ? DS.Ink.fill : .clear))
            .overlay { if isPicked { RoundedRectangle(DS.Radius.row).strokeBorder(scheme.accentColor.opacity(0.7), lineWidth: 1.5) } }
        }
        .buttonStyle(PressStyle(depth: 0.99)).accessibilityAddTraits(isPicked ? .isSelected : [])
        .disabled(track.access == .unsupported)
        .onHover { isHovered = $0 }
        .draggable(SongDrag.write(app.picks.meant(by: track).map(\.id))) { SongDrag.preview(app.picks.meant(by: track)) }
        .contextMenu {
            let meant = app.picks.meant(by: track)
            Button("Play") { play() }
            Button(meant.count == 1 ? "Add to Up Next" : "Add \(meant.count) Songs to Up Next") { app.playNext(meant) }
            Button(meant.count == 1 ? "Add to Queue" : "Add \(meant.count) Songs to Queue") { app.playLast(meant) }
            Button("Play After This Album") { app.queue(meant, "play after this album") { $0.playAfterAlbum($1, position: $2) } }
            Divider()
            if meant.count > 1 { Button("Add \(meant.count) Songs to Playlist…") { app.pickPlaylist(for: meant.map(\.id)) } } else { SongPlaces(track: track) }
            if let remove { Divider(); Button("Remove from Playlist", action: remove) }
        }
        .accessibilityLabel("\(track.title), \(track.artist)")
    }
    private var bars: some View {
        HStack(alignment: .bottom, spacing: 3) { ForEach([10.0, 17, 12], id: \.self) { Capsule().fill(scheme.accentColor).frame(width: 3.5, height: $0) } }
    }
}

/// Where a song leads, for every menu on a song.
struct SongPlaces: View {
    let track: Track
    @Environment(AppModel.self) private var app
    var body: some View {
        Button("Add to Playlist…") { app.pickPlaylist(for: [track.id]) }
        Button("Add to Favorites") { Task { try? await app.library.setFavorite([track.id], true); app.say("Added to Favorites") } }
        if !track.album.isEmpty { Button("Go to Album") { app.open(.album(track.albumID)) } }
        if !track.shownAlbumArtist.isEmpty { Button("Go to Artist") { app.open(.artist(track.shownAlbumArtist)) } }
        if !track.genre.isEmpty { Button("Go to \(track.genre)") { app.open(.genre(track.genre)) } }
    }
}

/// The playing song, its line and the queue, beside the library.
private struct SidePanel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            if let track = app.player.current {
                Button { app.perform(.showNowPlaying) } label: {
                    HStack(spacing: DS.Space.n) {
                        CoverArt(cover: track.cover, name: track.coverName, radius: 20).frame(maxWidth: 120)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(track.title).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.7)
                            Text(track.artist).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }.buttonStyle(PressStyle(depth: 0.98))
                LyricLine(font: DS.Font.heading)
            }
            QueueList(showsHistory: false)
        }.padding(DS.Space.n).glassPanel()
    }
}
