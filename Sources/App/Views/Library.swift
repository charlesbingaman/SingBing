import AppKit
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
                // Beside the customization menu in the smallest window there is no room for it.
                if space.size.width > 520 { SideMenu().frame(width: isNarrow ? 196 : DS.Size.rail).focusSection() }
                VStack(alignment: .leading, spacing: DS.Space.n) {
                    Crumbs(); Later(pictures: 1) { ContentView() }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // A lifted cover and its ring reach a little beyond the list.
                .clipShape(Rectangle().inset(by: -Lift.room)).focusSection()
                if app.queueIsShown { Later(pictures: 2) { SidePanel() }.frame(width: AppModel.queueWidth(in: space.size.width)).focusSection() }
            }
        }
        .onAppear { app.picks.followFavorites(in: app.library) }
        .task(id: app.index.all.isEmpty) {
            // Once there is something to find, and the page was seen for a moment.
            if !app.index.all.isEmpty, (try? await Task.sleep(for: .seconds(3))) != nil { app.hint(.find) }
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
                        Text("Search"); Spacer(); Text(app.key(of: .commandSearch)?.symbol ?? "").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
                    }
                    .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).padding(.horizontal, 14).frame(height: DS.Size.field)
                }.buttonStyle(PressStyle(kind: .tonal)).padding(.bottom, 10)
                // Without Apple Music downloads there is nothing to choose.
                if app.index.protected > 0 || app.settings.choices.origin != .all { OriginBar().padding(.bottom, 10) }
                ForEach(LibrarySection.main, id: \.self) { item($0.title, .section($0)) }
                HStack {
                    let isOpen = app.browser.place == .playlists
                    Button { app.open(.playlists) } label: { Text("Playlists").labelStyle().padding(.leading, 14).frame(maxWidth: .infinity, minHeight: DS.Size.touch, alignment: .leading) }
                        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isOpen)).tip("All playlists").accessibilityLabel("All playlists").accessibilityAddTraits(isOpen ? .isSelected : [])
                    Button { app.perform(.newPlaylist) } label: { Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(DS.Ink.secondary).frame(width: DS.Size.touch, height: DS.Size.touch) }
                        .buttonStyle(PressStyle(shape: AnyShape(Circle()))).tip("New playlist", shortcut: app.key(of: .newPlaylist)?.symbol).accessibilityLabel("New playlist")
                        .popMenu(isRow: false, light: .circle) { PopItem("New Playlist…") { app.perform(.newPlaylist) }; PopItem("Import Playlists…") { app.perform(.importPlaylists) } }
                }
                .background(RoundedRectangle(DS.Radius.row).fill(isNewTarget ? DS.Ink.fillStrong : .clear))
                .takesSongs($isNewTarget) { songs in app.startPlaylist(with: songs.map(\.id)) }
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
        .ownScrollBar()
        .safeAreaInset(edge: .bottom, spacing: 0) { if let reading = app.reading { ReadingCapsule(done: reading.done, total: reading.total).padding(DS.Space.s).transition(.opacity) } }
        .animation(DS.Motion.calm(), value: app.reading == nil).glassPanel()
    }
    private func playlist(_ list: Playlist) -> some View {
        item(list.name, .playlist(list.id), isTarget: target == list.id)
            .popMenu(isRow: true) { app.menu(of: list) }
            .takesSongs(Binding { target == list.id } set: { target = $0 ? list.id : target == list.id ? nil : target }, accepts: !list.isAppleMusic) { songs in app.add(songs.map(\.id), to: list) }
    }
    private func item(_ title: String, _ place: Place, _ count: Int? = nil, isTarget: Bool = false) -> some View {
        let isOpen = app.browser.path.contains(place) && !app.browser.place.isApple
        return Button { app.open(place) } label: {
            HStack {
                Text(title).font(DS.Font.row).lineLimit(1)
                Spacer(minLength: 4)
                if isTarget { Image(systemName: "plus").font(DS.Font.strong).foregroundStyle(app.now.scheme.accentColor) }
                if let count { Text(count.formatted()).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
            }
            .foregroundStyle(DS.Ink.primary).padding(.horizontal, 14).frame(height: DS.Size.touch)
        }.buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isOpen || isTarget)).accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// Both, only one's own files, or only Apple Music downloads.
private struct OriginBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // The narrow menu of a small window has room for one word.
        ViewThatFits(in: .horizontal) { bar("Apple Music"); bar("Apple") }
            .accessibilityElement(children: .contain).accessibilityLabel("Music to show")
    }
    private func bar(_ apple: String) -> some View {
        let all = [(AppCommand.showAllMusic, "All"), (.showLocalOnly, "Local"), (.showAppleMusicOnly, apple)]
        // Not by `commandContext`, which everything in the app changes.
        let now: AppCommand = switch app.settings.choices.origin { case .all: .showAllMusic; case .local: .showLocalOnly; case .appleMusic: .showAppleMusicOnly }
        return SegmentBar(options: all, selected: now, isGlass: false, isWide: true, explain: \.title) { app.perform($0) }
    }
}

extension AppModel {
    /// Before a playlist goes away, the page with all of them takes its place.
    func leave(_ list: PlaylistID) {
        if browser.place == .playlist(list) { browser.replace(with: .playlists) }
        browser.forget(.playlist(list))
    }
    func delete(_ list: Playlist) {
        leave(list.id)
        changePlaylist("\(list.isAppleMusic ? "Remove" : "Delete") \(list.name)", says: "\(list.isAppleMusic ? "Removed" : "Deleted") \(list.name)") { try await $0.delete(list.id) }
    }
}

/// Where we are, the way back, and how the list is shown.
private struct Crumbs: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let browser = app.browser
        HStack(spacing: 8) {
            if !browser.behind.isEmpty || !browser.ahead.isEmpty {
                arrow("chevron.left", .goBack, !browser.behind.isEmpty)
                arrow("chevron.right", .goForward, !browser.ahead.isEmpty)
            }
            // In Apple's catalog the way begins there, wherever somebody came from. Back still leads to that place.
            let start = browser.place.isApple ? (browser.path.lastIndex { !$0.isApple } ?? -1) + 1 : 0
            if browser.place.isApple { Text("Apple Music").font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
            ForEach(Array(browser.path.enumerated().dropFirst(start)), id: \.offset) { i, place in
                if i > 0, !hidesName(place) { Text("›").foregroundStyle(DS.Ink.tertiary).accessibilityHidden(true) }
                let isLast = i == browser.path.count - 1
                // Where one is already leads nowhere, so it is a heading and no button.
                if isLast { if !hidesName(place) { Text(name(place)).font(DS.Font.row).foregroundStyle(DS.Ink.primary).lineLimit(1).frame(minHeight: DS.Size.touch).accessibilityAddTraits(.isHeader) } } else {
                    Button { browser.back(to: i) } label: { Text(name(place)).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(minHeight: DS.Size.touch) }.buttonStyle(PressStyle(kind: .link))
                        // A long name beside it gets shorter first.
                        .layoutPriority(place == .playlists ? 1 : 0).tip(place == .playlists ? "All playlists" : "")
                }
            }
            Spacer()
            options
        }
        .frame(height: DS.Size.touch)
        .task(id: browser.path) { await app.picks.readTitles(on: browser.path, in: app.library) }
    }
    private func arrow(_ symbol: String, _ command: AppCommand, _ isOn: Bool) -> some View {
        arrow(symbol, command.title, shortcut: app.key(of: command)?.symbol, isOn) { app.perform(command) }
    }
    private func arrow(_ symbol: String, _ name: String, shortcut: String? = nil, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.touch, height: DS.Size.touch) }
            .buttonStyle(PressStyle(shape: AnyShape(Circle()))).disabled(!isOn).tip(isOn ? name : name == AppCommand.goBack.title ? "Nothing to go back to" : name == AppCommand.goForward.title ? "Nothing to go forward to" : name, shortcut: isOn ? shortcut : nil).accessibilityLabel(name)
    }
    @ViewBuilder private var options: some View {
        let browser = app.browser
        switch app.browser.content {
        case .songs:
            PopUpButton(title: "Sort by", options: TrackSort.allCases.map { ($0, $0 == .lastPlayed ? "Last played" : $0.rawValue.capitalized) }, selected: browser.sort) { browser.sort = $0 }.fixedSize()
            arrow(app.browser.isDescending ? "arrow.down" : "arrow.up", "Turn the order around", true) { browser.isDescending.toggle() }
        case .albums:
            if app.browser.place == .section(.albums) {
                PopUpButton(title: "Sort by", options: AlbumSort.allCases.map { ($0, $0.rawValue.capitalized) }, selected: browser.albumSort) { browser.albumSort = $0 }.fixedSize()
            }
            SegmentBar(options: [(AlbumView.grid, "Grid"), (.list, "List")], selected: app.settings.choices.albumView, isGlass: false, isSmall: true) { app.settings.choices.albumView = $0 }
        case .playlist(let list, _): PlaylistOptions(list: list)
        case .playlists: PlaylistsOptions()
        default: EmptyView()
        }
    }
    /// Beside the buttons of a playlist only a letter or two would be left of its name, which the page itself has in large.
    private func hidesName(_ place: Place) -> Bool { if case .playlist = place { app.isNarrow } else { false } }
    private func name(_ place: Place) -> String {
        switch place {
        case .section(let section): return section.title
        case .artist(let name), .genre(let name), .composer(let name): return name
        case .album(let id):
            // Nothing for the few milliseconds until the name is there, rather than a wrong word.
            let title: String? = if case .album(let album, _, _, _) = app.browser.content, album.id == id { album.title } else { app.picks.titles[id] }
            return title.map { $0.isEmpty ? "No album" : $0 } ?? (app.browser.shown == place ? "Album" : "…")
        case .playlist(let id): return app.browser.playlists.first { $0.id == id }?.name ?? "Playlist"
        case .playlists: return Page.playlists.title
        case .apple(let place): return place.name
        }
    }
}

private struct ContentView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // Two of them for the moment in which one goes and the other comes.
        ZStack(alignment: .topLeading) {
            page.id(app.browser.shown).transition(.opacity)
        }
        .animation(app.browser.shown?.isList == true ? DS.Motion.swap : nil, value: app.browser.shown)
    }
    /// Each place is a page of its own, which begins at its top or where it was left.
    private var page: some View {
        Group {
            if app.browser.shown == nil { LoadingRows() } else {
                switch app.browser.content {
                case .empty: Blank()
                case .headings(let all, let section): if all.isEmpty { Blank() } else { Headings(all: all, section: section) }
                case .albums(let all): if all.isEmpty { Blank() } else { Albums(all: all) }
                case .songs(let all, let source): if all.isEmpty { Blank() } else { Songs(all: all, source: source) }
                case .group(let title, let kind, let albums, let songs): if songs.isEmpty { Blank() } else { Group_(title: title, kind: kind, albums: albums, songs: songs) }
                case .album(let album, let songs, let more, let moreTitle): AlbumPage(album: album, songs: songs, more: more, moreTitle: moreTitle)
                case .playlist(let list, let entries): PlaylistPage(list: list, entries: entries)
                case .playlists: PlaylistsPage()
                case .apple(let place): ApplePageView(place: place)
                }
            }
        }
    }
}

/// How far the music is read, at the foot of the side menu. Meanwhile everything else can be used.
private struct ReadingCapsule: View {
    let done: Int, total: Int
    var body: some View {
        VStack(spacing: DS.Space.xs) {
            ViewThatFits(in: .horizontal) {
                Text("Reading your music. \(numbers)")
                Text(numbers)
            }.font(DS.Font.caption).monospacedDigit().foregroundStyle(DS.Ink.primary).lineLimit(1)
            WorkBar(part: Double(done) / Double(max(total, 1)))
        }
        .padding(.horizontal, DS.Space.n).frame(maxWidth: .infinity, minHeight: DS.Size.touch).background(DS.Ink.solid, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.line))
        .accessibilityElement(children: .ignore).accessibilityLabel("Reading your music, \(numbers)")
    }
    private var numbers: String { "\(done.formatted()) of \(total.formatted())" }
}

/// Why there is nothing on the page, and what can be done about it.
private struct Blank: View {
    @Environment(AppModel.self) private var app
    /// Between choosing a folder and the first song there is a moment in which nobody knows yet whether it is empty.
    @State private var isSure = false
    var body: some View {
        let isKnown = isSure || app.reading != nil || !app.index.all.isEmpty
        Group { if isKnown { words } else { LoadingRows() } }
            .task(id: isKnown) { if !isKnown, (try? await Task.sleep(for: .seconds(1.5))) != nil { isSure = true } }
    }
    private func showSongs() { app.open(.section(.songs)) }
    @ViewBuilder private var words: some View {
        let browser = app.browser
        if app.reading != nil, app.index.all.isEmpty {
            EmptyPage(title: "Reading your music…", text: "Songs appear here as soon as SingBing finds them in your music folder.")
        } else if case .section(let section) = browser.place {
            if browser.content == .empty {
                EmptyPage(title: "This list couldn't be read", text: "Your music files are as they were.", button: "Try again") { browser.reload() }
            } else if app.index.all.isEmpty {
                EmptyPage(title: "No music yet", text: "SingBing found no songs in your music folder.", button: "Look for new music") { app.perform(.rescan) }
            } else if browser.origin != .all, section != .appleMusic {
                EmptyPage(title: browser.origin == .local ? "No local files here" : "No Apple Music downloads here", text: "The side menu shows only a part of your music now.", button: "Show all music") { app.perform(.showAllMusic) }
            } else {
                switch section {
                case .favorites: EmptyPage(title: "No favorites yet", text: "Press \(app.key(of: .favorite)?.symbol ?? "the heart") while a song plays, or right-click or hold any song to keep it here.", button: "Show songs", action: showSongs)
                case .genres, .composers: EmptyPage(title: "No \(section.title.lowercased())", text: "None of your songs names one.", button: "Show songs", action: showSongs)
                case .needsReview: EmptyPage(title: "Nothing to review", text: "Every song has an artist and an album, and can be played.", button: "Show songs", action: showSongs)
                case .appleMusic: EmptyPage(title: "No Apple Music downloads", text: "There are none in your music folder. The search also finds songs in Apple Music.", button: "Search") { app.perform(.commandSearch) }
                default: EmptyPage(title: "Nothing here", text: "None of your songs belongs in this list.", button: "Look for new music") { app.perform(.rescan) }
                }
            }
        } else {
            EmptyPage(title: "No longer in your library", text: "Its songs may have been moved or deleted.", button: "Show albums") { app.open(.section(.albums)) }
        }
    }
}

/// The mark, one line, one more below it, and at most one button.
struct EmptyPage: View {
    let title: String, text: String
    var button: String?
    var action: () -> Void = {}
    var body: some View {
        VStack(spacing: DS.Space.s) {
            Mark().fill(DS.Ink.off).frame(width: 48, height: 48 * Mark.size.height / Mark.size.width).padding(.bottom, DS.Space.s).accessibilityHidden(true)
            Text(title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
            Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
            if let button { ActionButton(title: button, action: action).padding(.top, DS.Space.s) }
        }
        .multilineTextAlignment(.center).padding(DS.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// SingBing's ring with the five bars, in one color. The numbers are those of docs/design-system/icon.
    private struct Mark: Shape {
        static let size = CGSize(width: 560, height: 400)
        func path(in rect: CGRect) -> Path {
            var path = Path(roundedRect: CGRect(origin: .zero, size: Self.size).insetBy(dx: 17, dy: 17), cornerRadius: 115, style: .continuous).strokedPath(StrokeStyle(lineWidth: 34))
            for (at, height) in [120.0, 210, 150, 250, 96].enumerated() { path.addRoundedRect(in: CGRect(x: 98 + Double(at) * 80, y: 200 - height / 2, width: 44, height: height), cornerSize: CGSize(width: 22, height: 22)) }
            return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / Self.size.width, y: rect.height / Self.size.height))
        }
    }
}

/// While nobody knows yet what belongs here. Most lists are there before anything of it is seen.
struct LoadingRows: View {
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isLate = false
    @State private var isSwept = false
    var body: some View {
        Group {
            if isLate {
                rows(DS.Ink.fillFaint)
                    .overlay {
                        GeometryReader { space in
                            let band = space.size.width * 0.3
                            LinearGradient(colors: [.clear, DS.Ink.fillFaint, .clear], startPoint: .leading, endPoint: .trailing).frame(width: band)
                                .offset(x: isSwept ? space.size.width : -band)
                        }.mask(rows(.white))
                    }
                    // It ends by itself, should the list never come.
                    .onAppear { if !isStill { withAnimation(.linear(duration: 1.4).repeatCount(20, autoreverses: false)) { isSwept = true } } }
                    .transition(.opacity)
            } else { Color.clear }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
        .accessibilityElement().accessibilityLabel("Loading")
        .task {
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            withAnimation(DS.Motion.hoverOut) { isLate = true }
        }
    }
    private func rows(_ color: Color) -> some View {
        VStack(spacing: DS.Size.rowGap) {
            ForEach(0..<6, id: \.self) { at in
                HStack(spacing: 14) {
                    RoundedRectangle(DS.Radius.thumb).fill(color).frame(width: DS.Size.thumb, height: DS.Size.thumb)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule(style: .circular).fill(color).frame(width: [220.0, 280, 180, 250, 200, 300][at], height: 14)
                        Capsule(style: .circular).fill(color).frame(width: [140.0, 110, 160, 120, 150, 130][at], height: 11)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 10).frame(height: DS.Size.songRow)
            }
        }
    }
}

// MARK: The place in a list

extension View {
    /// Brings a list back to where it was left, also after another page was open. Around the list and its scroll bar.
    /// - Parameter order: how it is sorted or drawn. Each order has a height of its own.
    func keepsPlace(_ order: String = "") -> some View { modifier(PlaceKeeper(order: order)) }
}
private struct PlaceKeeper: ViewModifier {
    let order: String
    @Environment(AppModel.self) private var app
    @State private var way = Way()
    /// Nothing is seen for the moment until the list is there, rather than its top.
    @State private var isGoing = false
    /// Not observed: it changes with every step of a scroll.
    @MainActor private final class Way {
        /// Of when the page came. While it leaves, the browser is elsewhere already.
        var place: Place?
        /// Where it still has to go.
        var wanted: Double?
        /// Another order came, and nobody has scrolled in it yet.
        var beginsAtTop = false
        let finder = ScrollFinder()
    }
    func body(content: Content) -> some View {
        content
            .background { Finder(view: way.finder).allowsHitTesting(false).accessibilityHidden(true) }
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, now in
                if let place = way.place, way.wanted == nil { app.picks.keep(now, at: .init(place: place, order: order)) }
            }
            // Whoever scrolls is not pulled back.
            .onScrollPhaseChange { _, phase in if phase == .interacting || phase == .tracking { (way.wanted, way.beginsAtTop) = (nil, false) } }
            .opacity(isGoing ? 0 : 1)
            .onAppear {
                way.place = app.browser.shown
                app.picks.forgetDepths(outside: app.browser.path + (app.browser.behind + app.browser.ahead).flatMap(\.path))
                aim(order)
                isGoing = way.wanted != nil
            }
            .onChange(of: order) { _, new in aim(new); way.beginsAtTop = way.wanted == nil; if way.beginsAtTop { way.finder.scroll(to: 0) } }
            .task(id: order) {
                // A long list knows its height only once some of its rows are made, so this takes a few frames.
                for _ in 0..<12 {
                    guard let wanted = way.wanted else { break }
                    if way.finder.scroll(to: wanted) { way.wanted = nil; break }
                    guard (try? await Task.sleep(for: .milliseconds(16))) != nil else { return }
                }
                way.wanted = nil
                if isGoing { isGoing = false }
                // While its tiles change places, a grid can move a little by itself.
                for _ in 0..<6 where way.beginsAtTop {
                    guard (try? await Task.sleep(for: .milliseconds(16))) != nil else { return }
                    if way.beginsAtTop { way.finder.scroll(to: 0) }
                }
                way.beginsAtTop = false
            }
    }
    private func aim(_ order: String) {
        guard let place = way.place else { return }
        let depth = app.picks.depth(at: .init(place: place, order: order))
        way.wanted = depth > 1 ? depth : nil
    }
    private struct Finder: NSViewRepresentable {
        let view: ScrollFinder
        func makeNSView(context: Context) -> ScrollFinder { view }
        func updateNSView(_ view: ScrollFinder, context: Context) {}
    }
}
/// Finds the list it lies behind. The list's own scroll bar holds its `ScrollPosition` already, and a second one is not listened to.
private final class ScrollFinder: NSView {
    private weak var list: NSScrollView?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// - Returns: whether the list is there now.
    @discardableResult func scroll(to y: Double) -> Bool {
        if list?.window == nil { list = find() }
        guard let list else { return false }
        let clip = list.contentView, most = max((list.documentView?.frame.height ?? 0) - clip.bounds.height, 0)
        if abs(clip.bounds.minY - y) > 0.5 { clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(y, most))); list.reflectScrolledClipView(clip) }
        return abs(clip.bounds.minY - y) < 1
    }
    private func find() -> NSScrollView? {
        guard window != nil else { return nil }
        let here = convert(bounds, to: nil)
        func search(_ view: NSView) -> NSScrollView? {
            if let list = view as? NSScrollView { let there = list.convert(list.bounds, to: nil); return abs(there.midX - here.midX) < 2 && abs(there.midY - here.midY) < 2 ? list : nil }
            for one in view.subviews { if let found = search(one) { return found } }
            return nil
        }
        var above = superview
        while let view = above { if let found = search(view) { return found }; above = view.superview }
        return nil
    }
}

/// How far the light of a row stays away from the edges of a list that fills the page or a card.
let rowInset = 8.0

/// Room around a list for what grows under the pointer or wears a ring, without moving anything.
private enum Lift { static let room = 8.0 }
extension View {
    func insideRoom() -> some View { padding([.horizontal, .top], Lift.room) }
    func withRoom() -> some View { padding([.horizontal, .top], -Lift.room) }
}

// MARK: Tiles

private struct Albums: View {
    let all: [Album]
    @Environment(AppModel.self) private var app
    @State private var pinched: Double?
    var body: some View {
        ScrollView {
            if app.settings.choices.albumView == .grid {
                AlbumGrid(all: all).padding(.bottom, DS.Space.l).insideRoom()
            } else {
                LazyVStack(spacing: 2) { ForEach(all) { AlbumRow(album: $0) } }.padding(.horizontal, rowInset).padding(.bottom, DS.Space.l).insideRoom()
            }
        }
        .pageScrollBar()
        .walks(all, least: app.settings.choices.albumView == .grid ? app.settings.choices.tileWidth : nil, gap: AlbumGrid.gap) { .album($0.id) }
        .keepsPlace([app.settings.choices.albumView.rawValue, app.browser.origin.rawValue, app.browser.place == .section(.albums) ? app.browser.albumSort.rawValue : ""].joined(separator: " "))
        .withRoom()
        // A pinch changes how many fit in a row.
        .simultaneousGesture(MagnifyGesture().onChanged { value in
            if pinched == nil { pinched = app.settings.choices.tileWidth }
            app.settings.choices.tileWidth = min(max((pinched ?? 160) * value.magnification, 110), 280)
        }.onEnded { _ in pinched = nil })
    }
}

struct AlbumGrid: View {
    static let gap = 20.0
    let all: [Album]
    @Environment(AppModel.self) private var app
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: app.settings.choices.tileWidth, maximum: app.settings.choices.tileWidth * 1.5), spacing: Self.gap, alignment: .top)], alignment: .leading, spacing: 22) {
            ForEach(all) { AlbumTile(album: $0) }
        }
    }
}

private struct AlbumTile: View {
    let album: Album
    @Environment(AppModel.self) private var app
    var body: some View {
        Stepwise(isUrgent: app.tiles.cursor == .album(album.id)) { app.open(.album(album.id)) } look: {
            VStack(alignment: .leading, spacing: 3) {
                CoverArt(cover: album.cover, name: album.coverName, radius: DS.Radius.tile)
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(.white.opacity(0.1), lineWidth: 1)).padding(.bottom, 5)
                Text(album.title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1)
                HStack(spacing: DS.Space.xs) {
                    Text(album.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                    if album.isStreamed { SourceSymbol(size: 14, ink: DS.Ink.off) }
                }
            }
        } whole: { WholeTile(album: album) }
    }
}
private struct WholeTile: View {
    let album: Album
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isHovered = false
    var body: some View {
        // Where the arrow keys are, it is lifted as under the pointer, and the cover has the ring of the keyboard.
        let isRinged = app.tiles.cursor == .album(album.id), isUp = isHovered || isRinged
        Button { app.open(.album(album.id)) } label: {
            VStack(alignment: .leading, spacing: 3) {
                CoverArt(cover: album.cover, name: album.coverName, radius: DS.Radius.tile).looksForCover(of: album.id, hasCover: album.cover != nil)
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(.white.opacity(0.1), lineWidth: 1)).overlay(MenuLight(shape: .corners(DS.Radius.tile)))
                    .overlay { if isRinged { RoundedRectangle(DS.Radius.tile + 3).stroke(.white, lineWidth: 2).padding(-3) } }
                    .overlay(alignment: .bottomTrailing) {
                        if isHovered {
                            Button { play() } label: {
                                KeySymbol(kind: .play).fill(scheme.accentColor).frame(width: 24, height: 24).frame(width: 56, height: 56)
                                    .overlay(Circle().strokeBorder(scheme.accentColor, lineWidth: DS.Size.ring)).background(.black.opacity(0.45), in: Circle())
                            }.buttonStyle(PressStyle(kind: .ring, shape: AnyShape(Circle()))).padding(8).transition(.opacity).tip("Play \(album.title)").accessibilityLabel("Play \(album.title)")
                        }
                    }
                    .shadow(color: .black.opacity(isUp ? 0.5 : 0), radius: 14, y: 12)
                    .scaleEffect(isUp && !isStill ? 1.03 : 1)
                    .animation(DS.Motion.hover, value: isUp)
                    .padding(.bottom, 5)
                Text(album.title).wholeName(album.title, DS.Font.strong).foregroundStyle(DS.Ink.primary)
                HStack(spacing: DS.Space.xs) {
                    Text(album.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                    if album.isStreamed { SourceMark(.all, isLit: isHovered) }
                }
            }
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare, outset: 3)).onHover { isHovered = $0 }
        .carries { carried(album, app) }
        .popMenu(isRow: false, light: nil) { app.menu(of: album) }
        .accessibilityLabel("\(album.title), \(album.artist)" + (album.isStreamed ? ", " + MusicSource.spoken : "")).accessibilityAddTraits(isRinged ? .isSelected : [])
    }
    private func play() { Task { if let (songs, source) = await app.songs(in: .album(album.id), origin: app.settings.choices.origin) { app.play(songs, from: source) } } }
}

@MainActor private func carried(_ album: Album, _ app: AppModel) -> Carry.Item {
    Carry.Item(title: album.title, detail: album.artist, cover: album.cover, coverName: album.coverName, count: album.trackCount) { await app.songs(in: .album(album.id), origin: app.settings.choices.origin)?.0 ?? [] }
}

private struct AlbumRow: View {
    let album: Album
    @Environment(AppModel.self) private var app
    var body: some View {
        let isRinged = app.tiles.cursor == .album(album.id)
        Stepwise(isUrgent: isRinged) { app.open(.album(album.id)) } look: { look { SourceSymbol(size: 14, ink: DS.Ink.off) } } whole: { whole(isRinged) }
    }
    private func look(@ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 14) {
            CoverArt(cover: album.cover, name: album.coverName, size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) { Text(album.title).font(DS.Font.row); HStack(spacing: DS.Space.xs) { Text(album.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary); if album.isStreamed { mark() } } }.lineLimit(1)
            Spacer()
            Text(album.year.map(String.init) ?? "").frame(width: 60, alignment: .trailing)
            Text("\(album.trackCount)").frame(width: 50, alignment: .trailing)
        }.font(DS.Font.number).foregroundStyle(DS.Ink.primary).padding(.horizontal, 10).frame(height: app.settings.choices.largeRows ? 76 : 66)
    }
    private func whole(_ isRinged: Bool) -> some View {
        Button { app.open(.album(album.id)) } label: { look { SourceMark(.all) } }
        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isRinged)).ringed(isRinged).carries { carried(album, app) }.popMenu(isRow: true) { app.menu(of: album) }
        .accessibilityLabel([album.title, album.artist, album.year.map(String.init), "\(album.trackCount) \(album.trackCount == 1 ? "song" : "songs")", album.isStreamed ? MusicSource.spoken : nil].compactMap { $0 }.joined(separator: ", "))
    }
}

extension Album {
    /// Every song of it is an Apple Music download.
    var isStreamed: Bool { trackCount > 0 && openCount == 0 }
}

extension AppModel {
    @PopItems fileprivate func menu(of album: Album) -> [PopItem] {
        let with: (@escaping ([Track], QueueSource) -> Void) -> Void = { use in Task { if let (songs, source) = await self.songs(in: .album(album.id), origin: self.settings.choices.origin) { use(songs, source) } } }
        PopItem.source(album.isStreamed ? .all : nil)
        PopItem("Play") { with { self.play($0, from: $1) } }
        PopItem("Shuffle") { with { self.shuffle($0, from: $1) } }
        PopItem("Add to Up Next") { with { songs, _ in self.playNext(songs) } }
        PopItem("Add to Queue") { with { songs, _ in self.playLast(songs) } }
        PopItem.divider
        PopItem("Add to Playlist…") { with { songs, _ in self.pickPlaylist(for: songs.map(\.id)) } }
        PopItem("Go to Artist") { self.open(.artist(album.artist)) }
    }
    /// Adds or removes, by what the songs are. Of several, it removes only if all of them are favorites.
    func favoriteItem(_ ids: [TrackID]) -> PopItem {
        picks.followFavorites(in: library)
        let isOn = !ids.isEmpty && picks.favorites.isSuperset(of: ids), what = ids.count == 1 ? "" : "\(ids.count) Songs "
        return PopItem(isOn ? "Remove \(what)from Favorites" : "Add \(what)to Favorites") { self.setFavorites(ids, !isOn) }
    }
    func setFavorites(_ ids: [TrackID], _ isOn: Bool) {
        // Now Playing has a heart for the playing song, which answers by itself.
        if let track = now.track, ids.contains(track.id), now.isFavorite != isOn {
            now.toggleFavorite()
            if ids.count == 1 { return }
        }
        Task {
            do {
                try await library.setFavorite(ids, isOn)
                let what = ids.count == 1 ? index[ids[0]]?.title ?? "1 song" : "\(ids.count) songs"
                say(isOn ? "Added to Favorites: \(what)" : "Removed from Favorites: \(what)")
            } catch { say("The favorites couldn't be saved. Try it once more.", isProblem: true) }
        }
    }
    /// What a click on a song does, or Return: the playing one pauses or goes on, any other one starts.
    func press(_ track: Track, orPlay start: () -> Void) {
        guard player.queue.current?.track == track.id else { return start() }
        // The second click of a double click would stop what the first one started.
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown, event.clickCount > 1 { return }
        player.togglePlay()
    }
    /// How a song's row stands, for VoiceOver.
    func spokenState(of track: Track) -> String {
        var parts: [String] = []
        if player.queue.current?.track == track.id { parts.append(player.isPlaying ? "Playing" : "Paused") }
        switch track.access { case .protected: parts.append(MusicSource.spoken); case .unsupported: parts.append("Can't be played on this Mac"); default: break }
        return parts.joined(separator: ", ")
    }
    /// Where a song leads, for every menu on a song.
    @PopItems func places(of track: Track) -> [PopItem] {
        PopItem("Add to Playlist…") { self.pickPlaylist(for: [track.id]) }
        favoriteItem([track.id])
        // A song without a file is in no album of the library, but Apple's catalog has it.
        if track.isStream, apple.isHere {
            if !track.album.isEmpty { PopItem("Go to Album") { self.apple.openAlbum(of: track) } }
            PopItem("Go to Artist") { self.apple.openArtist(of: track) }
        } else if !track.isStream {
            if !track.album.isEmpty { PopItem("Go to Album") { self.open(.album(track.albumID)) } }
            if !track.shownAlbumArtist.isEmpty { PopItem("Go to Artist") { self.open(.artist(track.shownAlbumArtist)) } }
            if !track.genre.isEmpty { PopItem("Go to \(track.genre)") { self.open(.genre(track.genre)) } }
        }
    }
}

/// Artists, genres or composers.
private struct Headings: View {
    private static let least = 300.0, gap = 12.0
    let all: [Heading]
    let section: LibrarySection
    @Environment(AppModel.self) private var app
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.least), spacing: Self.gap)], spacing: 6) {
                ForEach(all) { one in
                    HeadingRow(one: one, place: place(one))
                }
            }.padding(.bottom, DS.Space.l).insideRoom()
        }.pageScrollBar().walks(all, least: Self.least, gap: Self.gap, place: place).keepsPlace(app.browser.origin.rawValue).withRoom()
    }
    private func place(_ one: Heading) -> Place { switch section { case .genres: .genre(one.name); case .composers: .composer(one.name); default: .artist(one.name) } }
}
/// A view of its own, so that the arrow keys draw two of them anew and not the whole page.
private struct HeadingRow: View {
    let one: Heading, place: Place
    @Environment(AppModel.self) private var app
    var body: some View {
        let isRinged = app.tiles.cursor == place
        Stepwise(isUrgent: isRinged) { app.open(place) } look: { look } whole: {
            Button { app.open(place) } label: { look }
                .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isRinged)).ringed(isRinged).accessibilityAddTraits(isRinged ? .isSelected : [])
                .popMenu(isRow: true) {
                    PopItem("Play") { with { app.play($0, from: $1) } }
                    PopItem("Shuffle") { with { app.shuffle($0, from: $1) } }
                    PopItem("Add to Queue") { with { songs, _ in app.playLast(songs) } }
                }
        }
    }
    private var look: some View {
        HStack(spacing: 14) {
            CoverArt(cover: one.cover, name: one.name, size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) {
                Text(one.name).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                Text("\(one.albumCount) \(one.albumCount == 1 ? "album" : "albums") · \(one.trackCount) \(one.trackCount == 1 ? "song" : "songs")").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1)
            Spacer(minLength: 0)
        }.padding(8)
    }
    private func with(_ use: @escaping ([Track], QueueSource) -> Void) { Task { if let (songs, source) = await app.songs(in: place, origin: app.settings.choices.origin) { use(songs, source) } } }
}

// MARK: Pages

/// Play, Shuffle and both ways into the queue for a list of songs.
struct Actions: View {
    let songs: [Track]
    let source: QueueSource
    @Environment(AppModel.self) private var app
    var body: some View {
        let queue = app.player.queue, isHere = queue.source == source && queue.current?.isAdded == false
        HeadButtons(isHere: isHere, isPlaying: isHere && app.player.isPlaying, isShuffled: isHere && queue.shuffle != .off, why: songs.isEmpty ? HeadButtons.noSongs : nil,
                    play: { if isHere { app.player.togglePlay() } else { app.play(songs, from: source) } }, shuffle: { app.shuffle(songs, from: source) },
                    next: { app.playNext(songs) }, last: { app.playLast(songs) })
    }
}
/// The same four in the head of every list, also of those in Apple Music. Each says in the button what came of it.
struct HeadButtons: View {
    static let noSongs = "There are no songs in this list"
    let isHere: Bool, isPlaying: Bool, isShuffled: Bool
    /// Why they are switched off. Nil if they aren't.
    let why: String?
    let play: () -> Void, shuffle: () -> Void
    let next: () -> Bool, last: () -> Bool
    private enum Words { case all, short, play, none }
    var body: some View {
        // In a small window the words get shorter, then only symbols are left.
        ViewThatFits(in: .horizontal) { row(.all); row(.short); row(.play); row(.none) }.disabled(why != nil)
    }
    private func row(_ words: Words) -> some View {
        let isBare = words == .play || words == .none, isShort = words != .all
        // The two that add have all of their words or none.
        return HStack(spacing: isShort ? 8 : 10) {
            ActionButton(title: isPlaying ? "Pause" : "Play", short: words == .none ? "" : nil, symbol: isPlaying ? "pause.fill" : "play.fill", isMain: true, help: isPlaying ? "Pause" : isHere ? "Go on playing" : "Play from the start", why: why, action: play)
            ActionButton(title: "Shuffle", short: isBare ? "" : nil, symbol: "shuffle", isOn: isShuffled, help: "Play in a random order", why: why, action: shuffle)
            ActionButton(title: "Add to Up Next", short: isShort ? "" : nil, symbol: isShort ? "text.line.first.and.arrowtriangle.forward" : nil, done: "Added", help: "Plays right after this song", why: why, tries: next) {}
            ActionButton(title: "Add to Queue", short: isShort ? "" : nil, symbol: isShort ? "text.badge.plus" : nil, done: "Added", help: "Plays after everything else", why: why, tries: last) {}
        }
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
                        CoverArt(cover: album.cover, name: album.coverName, radius: DS.Radius.panel).looksForCover(of: album.id, hasCover: album.cover != nil).frame(width: app.pageWidth < 700 ? 88 : app.pageWidth < 1300 ? 130 : 190)
                            .popMenu(isRow: false, light: .corners(DS.Radius.panel)) { app.menu(of: album) }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 7) {
                                if !songs.isEmpty, songs.allSatisfy({ $0.access == .protected }) { SourceMark(.all, size: 12, isLit: true, isStop: true) }
                                Text(["Album", album.year.map(String.init), "\(songs.count) \(songs.count == 1 ? "song" : "songs")", "\(Int(songs.reduce(0) { $0 + $1.seconds } / 60)) min"].compactMap { $0 }.joined(separator: " · ")).labelStyle()
                            }
                            Text(album.title.isEmpty ? "No album" : album.title).font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                            Button { app.open(.artist(album.artist)) } label: { Text(album.artist).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).lineLimit(1) }.buttonStyle(PressStyle(kind: .link)).tip("Go to \(album.artist)")
                            Spacer(minLength: 8)
                            Actions(songs: songs, source: source)
                        }.frame(minHeight: app.pageWidth < 700 ? 88 : app.pageWidth < 1300 ? 130 : 190)
                    }
                    TwoColumns(songs: songs) { app.play(songs, from: source, at: $0) }.picks(songs) { app.play(songs, from: source, at: $0) }
                }
                .padding(DS.Space.l).glassPanel()
                if !more.isEmpty {
                    Text(moreTitle).labelStyle()
                    AlbumGrid(all: Array(more.prefix(18)))
                }
            }.padding(.bottom, DS.Space.l).insideRoom()
        }.pageScrollBar().followsPicks().keepsPlace().withRoom()
    }
}

/// Down the first column, then the second, as on a record's sleeve.
private struct TwoColumns: View {
    private static let gap = 20.0
    let songs: [Track]
    let play: (Int) -> Void
    @State private var width = 0.0
    var body: some View {
        let half = width > 640 && songs.count > 3 ? (songs.count + 1) / 2 : songs.count
        HStack(alignment: .top, spacing: Self.gap) {
            ForEach(half == songs.count ? [0] : [0, half], id: \.self) { start in
                LazyVStack(spacing: 2) {
                    ForEach(Array(songs.enumerated().dropFirst(start).prefix(half)), id: \.element.id) { i, track in
                        SongRow(track: track, style: .numbered) { play(i) }
                    }
                }
            }
        }
        .environment(\.rowsHaveKeys, (half == songs.count ? width : (width - Self.gap) / 2) >= DS.Size.rowWithKeys)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
    }
}

private struct Group_: View {
    let title: String, kind: LibrarySection, albums: [Album], songs: [Track]
    @Environment(AppModel.self) private var app
    var body: some View {
        let source = QueueSource(kind: kind == .genres ? .genre : kind == .composers ? .composer : .artist, name: title)
        ScrollView {
            // The songs stand as close as in every other list.
            LazyVStack(alignment: .leading, spacing: 2) {
                VStack(alignment: .leading, spacing: DS.Space.n) {
                    Text(title).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    Actions(songs: songs, source: source)
                    if !albums.isEmpty { Text("Albums").labelStyle().padding(.top, 10); AlbumGrid(all: albums) }
                    Text("Songs").labelStyle().padding(.top, 10)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, DS.Space.m)
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, track in SongRow(track: track, style: .cover) { app.play(songs, from: source, at: i) }.padding(.horizontal, rowInset) }
            }.givesRowsKeys().padding(.bottom, DS.Space.l).insideRoom()
        }.pageScrollBar().picks(songs) { app.play(songs, from: source, at: $0) }.followsPicks().keepsPlace().withRoom()
    }
}

private struct Songs: View {
    let all: [Track]
    let source: QueueSource
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            HStack(spacing: DS.Space.n) {
                Actions(songs: all, source: source).frame(maxWidth: .infinity, alignment: .leading)
                Text("\(all.count.formatted()) \(all.count == 1 ? "song" : "songs") · \(lengthText(all.reduce(0) { $0 + $1.seconds }))").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).lineLimit(1).fixedSize()
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, track in SongRow(track: track, style: .wide) { app.play(all, from: source, at: i) } }
                }.givesRowsKeys().padding(.horizontal, rowInset).padding(.bottom, DS.Space.l)
            }
            .pageScrollBar().picks(all) { app.play(all, from: source, at: $0) }.followsPicks()
            .keepsPlace("\(app.browser.sort.rawValue) \(app.browser.isDescending) \(app.browser.origin.rawValue)")
        }
    }
}

/// Such as "3 hr, 20 min", or "45 sec" for less than a minute.
func lengthText(_ seconds: Double) -> String {
    let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
    return Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated))
}

// MARK: Songs

extension View {
    /// Lets the keyboard and the mouse select in this list of songs.
    func picks(_ songs: [Track], start: @escaping (Int) -> Void) -> some View { modifier(Picking(songs: songs, start: start)) }
    /// Scrolls along with the arrow keys.
    func followsPicks() -> some View { modifier(PickFollower()) }
    /// Lets the arrow keys walk among covers or names, and scrolls along.
    /// - Parameter least: the smallest width of one, if there are several beside each other.
    func walks<One: Identifiable & Equatable>(_ all: [One], least: Double?, gap: Double, place: @escaping (One) -> Place) -> some View { walks([all], least: least, gap: gap, place: place) }
    /// Groups below each other, each with rows of its own.
    func walks<One: Identifiable & Equatable>(_ all: [[One]], least: Double?, gap: Double, place: @escaping (One) -> Place) -> some View { modifier(Walking(all: all, least: least, gap: gap, place: place)) }
    /// The ring of the row that the arrow keys are on.
    func ringed(_ isOn: Bool) -> some View { overlay { if isOn { RoundedRectangle(DS.Radius.row).stroke(.white, lineWidth: 2).padding(-1).allowsHitTesting(false) } } }
}
private struct Picking: ViewModifier {
    let songs: [Track]
    let start: (Int) -> Void
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        content.onAppear { offer(songs) }.onDisappear { app.picks.withdraw(songs) }
            .onChange(of: songs) { _, new in offer(new) }
    }
    private func offer(_ songs: [Track]) {
        app.picks.offer(songs) { [app, start] at in app.press(songs[at]) { start(at) } }
    }
}
private struct Walking<One: Identifiable & Equatable>: ViewModifier {
    let all: [[One]], least: Double?, gap: Double
    let place: (One) -> Place
    @Environment(AppModel.self) private var app
    @State private var width = 0.0
    func body(content: Content) -> some View {
        // As many as the grid puts beside each other.
        let columns = least.map { max(1, Int((width - 2 * Lift.room + gap) / ($0 + gap))) } ?? 1
        ScrollViewReader { reader in
            content
                .onChange(of: app.tiles.cursor) { _, cursor in if let cursor, let one = all.joined().first(where: { place($0) == cursor }) { reader.scrollTo(one.id) } }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .onAppear { offer(all, columns) }.onDisappear { app.tiles.withdraw(all.joined().map(place)) }
        .onChange(of: all) { _, new in offer(new, columns) }.onChange(of: columns) { _, new in offer(all, new) }
    }
    private func offer(_ all: [[One]], _ columns: Int) { app.tiles.offer(all.map { $0.map(place) }, columns: columns) { [app] in app.open($0) } }
}
private struct PickFollower: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.onChange(of: app.picks.cursor) { old, id in
                guard let id else { return }
                // To the song after it on the way, or its own ring would lie under the fade at the edge.
                let songs = app.picks.songs, at = songs.firstIndex { $0.id == id } ?? 0, from = old.flatMap { old in songs.firstIndex { $0.id == old } } ?? at
                let beyond = at + (at > from ? 1 : at < from ? -1 : 0)
                reader.scrollTo(songs.indices.contains(beyond) ? songs[beyond].id : id)
            }
        }
    }
}

/// A song in any list. A click plays it and the rest of the list follows. The playing one pauses.
struct SongRow: View {
    enum Style { case numbered, cover, wide }
    let track: Track
    let style: Style
    var remove: (() -> Void)?
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @State private var isHovered = false

    var body: some View {
        let isNow = app.player.queue.current?.track == track.id, isPicked = app.picks.ids.contains(track.id)
        // Only the playing row asks, so that the others stand still when the music pauses.
        let key = isNow && app.player.isPlaying ? OutlineKey.Kind.pause : .play
            HStack(spacing: 14) {
                if style == .numbered {
                    Group {
                        if isHovered, track.canPlay { KeySymbol(kind: key).fill(DS.Ink.primary).frame(width: 16, height: 16) } else if isNow { NowBars() } else { Text(track.number.map(String.init) ?? "·") }
                    }.font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 28, alignment: .leading)
                } else {
                    CoverArt(cover: track.cover, name: track.coverName, size: .row).frame(width: DS.Size.thumb).overlay {
                        let isKey = isHovered && track.canPlay
                        if isNow || isKey { RoundedRectangle(DS.Radius.thumb).fill(.black.opacity(0.45)).overlay { if isKey { KeySymbol(kind: key).fill(DS.Ink.primary).frame(width: 20, height: 20) } else { NowBars(isOnCover: true) } } }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).wholeName(track.title, DS.Font.row).foregroundStyle(isNow && !isPicked ? accentText : DS.Ink.primary)
                    if style != .numbered || track.artist != track.shownAlbumArtist { Text(track.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary) }
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if style == .wide, app.roomWidth > 1300 { Text(track.album).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                SourceMark(track, isLit: isHovered || isPicked || isNow)
                if track.access == .unsupported { Image(systemName: "nosign").foregroundStyle(DS.Ink.tertiary).tip("The Mac can't play this format") }
                // The same songs as in the menu.
                QueueSlot(isShown: (isHovered || isPicked) && track.canPlay) { app.playNext(app.picks.meant(by: track)) } last: { app.playLast(app.picks.meant(by: track)) }
                Text(clockText(track.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }
            .opacity(track.canPlay ? 1 : 0.5)
            .padding(.horizontal, 10)
            .frame(height: (style == .numbered ? DS.Size.numberRow : DS.Size.songRow) + (app.settings.choices.largeRows ? 10 : 0))
            .modifier(RowLook(isSelected: isPicked, isNow: isNow, isRinged: app.picks.isByKeys && Keyboard.shared.isUsed && app.picks.cursor == track.id, isHovered: $isHovered, play: start) { keys in
                if keys.contains(.shift) { app.picks.extend(to: track.id) } else if keys.contains(.command) { app.picks.toggle(track.id) } else if keys.isEmpty { app.picks.stand(on: track.id) }
            })
        .carries { let songs = app.picks.meant(by: track); return Carry.Item(title: track.title, detail: songs.count == 1 ? track.artist : "\(songs.count) songs", cover: track.cover, coverName: track.coverName, count: songs.count) { songs } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track.title), \(track.artist)").accessibilityValue(app.spokenState(of: track))
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default) { start() }
        .popMenu(isRow: true) {
            // The songs are gathered only when something is chosen, because every row on the screen asks for its menu.
            let count = isPicked ? app.picks.ids.count : 1, meant = { app.picks.meant(by: track) }
            if count == 1 { PopItem.source(MusicSource(track)) }
            if isNow { PopItem(key == .pause ? "Pause" : "Play") { app.player.togglePlay() } } else { PopItem("Play", isDisabled: track.access == .unsupported) { play() } }
            PopItem(count == 1 ? "Add to Up Next" : "Add \(count) Songs to Up Next") { app.playNext(meant()) }
            PopItem(count == 1 ? "Add to Queue" : "Add \(count) Songs to Queue") { app.playLast(meant()) }
            PopItem("Play After This Album") { app.queue(meant(), "play after this album") { $0.playAfterAlbum($1, position: $2) } }
            if isNow { PopItem("Play from the Start") { play() } }
            PopItem.divider
            if count > 1 { PopItem("Add \(count) Songs to Playlist…") { app.pickPlaylist(for: meant().map(\.id)) }; PopItem("New Playlist from Selection…") { app.startPlaylist(with: meant().map(\.id)) }; app.favoriteItem(Array(app.picks.ids)) } else { app.places(of: track) }
            if let remove { PopItem.divider; PopItem("Remove from Playlist") { remove() } }
        }
    }
    /// A song that can't be played says why.
    private func start() { app.press(track, orPlay: play) }
}

/// The playing song, its line and the queue, beside the library and the song views.
struct SidePanel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            if let track = app.player.current {
                Button { app.perform(.showNowPlaying) } label: {
                    HStack(spacing: DS.Space.n) {
                        CoverArt(cover: track.cover, name: track.coverName, radius: DS.Radius.thumb).frame(maxWidth: 120)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(track.title).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.7)
                            Text(track.artist).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }.buttonStyle(PressStyle(depth: DS.Depth.row)).tip("Now Playing", shortcut: app.key(of: .showNowPlaying)?.symbol)
                    .popMenu(isRow: false) { PopItem.source(MusicSource(track)); app.places(of: track) }
                LyricLine(font: DS.Font.heading)
            }
            QueueList(showsHistory: false)
        }.queueCard()
    }
}
