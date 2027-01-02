import AppKit
import Commands
import LivingColor
import MusicLibrary
import Shared
import SwiftUI

/// The window: the page and the strip, two pieces with a gap between them.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// A file or a folder from the Finder is over the window.
    @State private var isOver = false
    /// A playlist file that was dropped, for the import.
    @State private var playlistFile: URL?

    var body: some View {
        let edge = app.edge, gap = app.settings.choices.gapWidth
        let layout = edge.isUpright ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
        ZStack {
            layout {
                // Tab goes through one piece after the other, and not line by line across all of them.
                if edge == .top || edge == .left { strip(edge).focusSection() }
                beside(edge)
                if edge == .bottom || edge == .right { strip(edge).focusSection() }
            }
            // In a window the color runs to the edge. The black frame belongs to full screen.
            .padding(app.frame)
            .animation(DS.Motion.calm(), value: edge)
            .covered(isCovered)
            if let goal = app.stripGoal, goal != app.edge { StripGoal(edge: goal).transition(.opacity) }
            StripLight()
            overlays
            NoticeLayer(isOver: isOver)
            CarriedView()
            PopMenuLayer()
            TipLayer()
        }
        .showsLifted()
        .phoneSheet()
        .background { GapView(style: app.gap).contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .background(WindowWatcher(app: app))
        // A click on a song in a window behind others counts, as a click on a button does.
        .allowsWindowActivationEvents(true)
        .ignoresSafeArea()
        .coordinateSpace(.named("window"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { app.windowSize = $0 }
        // The window adds its title bar, 32 points, which the page lies under: 1080 by 700 in all.
        .frame(minWidth: 1080, minHeight: 668)
        .environment(\.scheme, app.now.scheme)
        .environment(\.glassStyle, app.settings.choices.glass)
        .environment(\.tips, .shared)
        // Here and not at each button: the Mac draws its blue ring around a button from outside.
        .focusEffectDisabled()
        .tint(app.now.scheme.accentColor)
        .modifier(OpensWindows())
        .dropDestination(for: URL.self) { urls, _ in urls.first.map(take) ?? false } isTargeted: { isOver = $0 }
        .onChange(of: app.panel) { if app.panel == nil { playlistFile = nil } }
    }

    /// A panel lies over the page and the strip. The customization menu stands beside them and covers nothing.
    private var isCovered: Bool { app.panel != nil && app.panel != .appearance }

    /// Something from the Finder. Another music folder is a large step, so that is asked first.
    private func take(_ url: URL) -> Bool {
        if isCovered { app.say("Close what is open first, then drop it again."); return false }
        switch app.look(at: url) {
        case .folder: app.show(.useFolder(url))
        case .firstFolder: app.use(folder: url)
        case .sameFolder: app.say("“\(url.lastPathComponent)” is your music folder already.")
        case .playlists: withAnimation(DS.Motion.calm()) { playlistFile = url; app.panel = .importPlaylists }
        case .other: app.say("Drop a music folder or a playlist file. Single songs can't be added."); return false
        }
        return true
    }

    private func strip(_ edge: Edge) -> some View {
        ControlStrip(edge: edge).padding(app.stripRoom(edge))
    }

    /// The page and, while it is open, the customization menu. The menu takes its width from the page and covers nothing.
    private func beside(_ edge: Edge) -> some View {
        HStack(spacing: app.settings.choices.gapWidth) {
            if app.menuIsOpen, app.menuEdge == .left { menu(edge).focusSection() }
            page(edge).focusSection()
            if app.menuIsOpen, app.menuEdge == .right { menu(edge).focusSection() }
        }
        .animation(isStill ? DS.Motion.still : DS.Motion.move, value: app.menuIsOpen)
    }
    private func menu(_ edge: Edge) -> some View {
        AppearancePanel(makesRoomForLights: !app.isFullScreen && app.menuEdge == .left)
            .frame(width: app.menuWidth).frame(maxHeight: .infinity)
            .modifier(MenuSurface(shape: PieceShape(inner: app.isFullScreen ? nil : edge, beside: app.menuEdge.opposite)))
            .transition(isStill ? .opacity : .move(edge: app.menuEdge == .left ? .leading : .trailing).combined(with: .opacity))
    }

    private func page(_ edge: Edge) -> some View {
        ZStack {
            if app.stageIsOpen { StageGround().transition(.opacity) } else {
                PageGround().transition(.opacity)
                // After the last song the color breathes out.
                Color.black.opacity(app.hasEnded ? 1 : 0).animation(isStill ? DS.Motion.still : app.hasEnded ? DS.Motion.breathOut : DS.Motion.fadeAway, value: app.hasEnded).allowsHitTesting(false)
            }
            if app.equalizerIsOpen { EqualizerGround(isMono: app.equalizer.isMono).transition(.opacity) }
            if !app.showsOnlyVisualizer {
                VStack(spacing: app.pageWidth < 620 ? DS.Space.m : DS.Space.n) {
                    TopBar().padding(.leading, !app.isFullScreen && (edge == .bottom || edge == .right) && !(app.menuIsOpen && app.menuEdge == .left) ? 60 : 0).focusSection()
                        .fadesWhenStill()
                    Group {
                        switch app.songView {
                        case .equalizer:
                            SongViewFrame(view: .equalizer) { EqualizerHead(desk: app.equalizer) } content: {
                                EqualizerPage(desk: app.equalizer, isPlaying: app.player.isPlaying, undoKey: app.key(of: .undoQueue)?.symbol, redoKey: app.key(of: .redoQueue)?.symbol) { text, undo in app.say(text, action: .init(title: "Undo", run: undo)) }
                            }.transition(.opacity)
                        case .karaoke: SongViewFrame(view: .karaoke) { BesideQueue { KaraokePage(width: $0) } }.transition(.opacity)
                        case .inside: SongViewFrame(view: .inside) { BesideQueue { _ in InsidePage() } }.transition(.opacity)
                        case nil:
                            switch app.page {
                            case .nowPlaying: NowPlayingPage()
                            case .library, .playlists: if needsFolder { WelcomeView() } else { LibraryPage() }
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                // The bar is close to the top: the cards get the height.
                .padding(.top, DS.Space.m).padding([.horizontal, .bottom], app.pageInset)
                .modifier(Settled(width: app.pageWidth, isOpen: app.menuIsOpen))
                .transition(.opacity)
            } else {
                // Only here: a double click that is waited for on the whole page makes every button on it answer late.
                InsideDoor(fades: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(StageRoom.page))
        .modifier(PageFrame())
        .clipShape(PieceShape(inner: app.isFullScreen ? nil : edge, beside: app.menuIsOpen ? app.menuEdge : nil))
        .overlay {
            PieceShape(inner: app.isFullScreen ? nil : edge, beside: app.menuIsOpen ? app.menuEdge : nil).strokeBorder(app.now.scheme.accentColor, lineWidth: 3)
                .opacity(isOver && !isCovered ? 1 : 0).animation(DS.Motion.hover, value: isOver).allowsHitTesting(false)
        }
    }

    private var needsFolder: Bool {
        switch app.folderStatus { case .notChosen: true; case .away: app.index.all.isEmpty; case .ready: false }
    }

    @ViewBuilder private var overlays: some View {
        // The customization menu is no overlay. It stands beside the page.
        if let panel = app.panel, panel != .appearance {
            DS.Ink.veil.onTapGesture { app.closePanel() }.accessibilityHidden(true).transition(.opacity)
            Group {
                switch panel {
                case .search: SearchPanel().padding(.top, SearchSize.fromTop).frame(maxHeight: .infinity, alignment: .top)
                case .appearance: EmptyView()
                case .shortcuts: ShortcutsPanel()
                case .addToPlaylist(let songs): AddToPlaylistPanel(songs: songs)
                case .newPlaylist(let songs): NewPlaylistPanel(songs: songs)
                case .rename(let list): RenamePanel(list: list)
                case .importPlaylists: ImportPanel(file: playlistFile)
                case .useFolder(let url): FolderPanel(url: url)
                }
            }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
            // The search comes with a movement of its own.
            .transition(isStill ? .opacity : panel == .search ? .asymmetric(insertion: .identity, removal: .scale(scale: 0.98).combined(with: .opacity).animation(.easeOut(duration: 0.14))) : .scale(scale: 0.97).combined(with: .opacity))
        }
    }
}

/// While the menu slides in or out, the page has the width that it ends with. Else every tile would be laid out again for each frame.
/// It lies over an empty ground that takes the room there is, so that its width never holds the window open.
private struct Settled: ViewModifier {
    let width: Double, isOpen: Bool
    func body(content: Content) -> some View {
        Color.clear.overlay(alignment: .topLeading) { content.frame(width: width > 0 ? width : nil).animation(nil, value: isOpen) }
    }
}

/// The moving color below every page, and the visualizer on top of it.
private struct PageGround: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let input = app.living(reduceMotion: isStill), choices = app.settings.choices
        // The party layout has the visualizer in a card of its own.
        let isCard = app.page == .nowPlaying && choices.layout == .party
        if app.showsOnlyVisualizer || (choices.visualizer != nil && !isCard) {
            Visualizer(input, style: choices.visualizer ?? .halftone, isBehindText: !app.showsOnlyVisualizer) { [levels = app.levels] in levels.now() }
                // With a card of its own it rests here, so that there are not two at full strength.
                .overlay { if app.showsCards, choices.cards.has(.visualizer) { Color.black.opacity(0.65).allowsHitTesting(false) } }
        } else { LivingBackground(input) }
    }
}

/// The same dark ground as the strip, so that its choices are read easily beside any color.
private struct MenuSurface: ViewModifier {
    let shape: PieceShape
    func body(content: Content) -> some View {
        content.background(LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom), in: shape)
            .clipShape(shape).overlay(shape.strokeBorder(DS.Ink.line, lineWidth: 1).allowsHitTesting(false))
    }
}

/// What lies between the pieces.
private struct GapView: View {
    let style: GapStyle
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    var body: some View {
        switch style {
        case .black: Color.black
        case .desktop: if isOpaque { DS.Ink.plainGap } else { DesktopFrost() }
        case .scheme:
            ZStack {
                Color(.sRGB, red: 0.04, green: 0.04, blue: 0.047)
                LinearGradient(colors: [scheme.field1Color, scheme.accentColor.opacity(0.42), scheme.field2Color], startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.62)
            }.animation(.easeInOut(duration: 0.6), value: scheme)
        }
    }
}

private struct DesktopFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        (view.blendingMode, view.material, view.state) = (.behindWindow, .fullScreenUI, .active)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Tells the model about full screen and whether anything of the window can be seen.
private struct WindowWatcher: NSViewRepresentable {
    let app: AppModel
    func makeNSView(context: Context) -> Watcher { Watcher(app) }
    func updateNSView(_ view: Watcher, context: Context) {}

    final class Watcher: NSView {
        private let app: AppModel
        private var tasks: [Task<Void, Never>] = []
        init(_ app: AppModel) { self.app = app; super.init(frame: .zero) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            tasks.forEach { $0.cancel() }
            tasks = []
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            // The gap and the top bar move the window. Everywhere would take the drags of songs and of the strip.
            window.isMovableByWindowBackground = false
            look(window)
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.willExitFullScreenNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didExitFullScreenNotification, NSWindow.didChangeScreenNotification] {
                tasks.append(Task { [weak self, weak window] in
                    for await _ in NotificationCenter.default.notifications(named: name, object: window).map({ _ in () }) {
                        guard let self, let window else { return }
                        self.look(window)
                    }
                })
            }
        }
        private func look(_ window: NSWindow) {
            let isFull = window.styleMask.contains(.fullScreen), isSeen = window.occlusionState.contains(.visible)
            if app.isFullScreen != isFull { app.isFullScreen = isFull }
            let hasBlack = isFull && (window.screen?.safeAreaInsets.top ?? 0) > 0
            if app.hasBlackAbove != hasBlack { app.hasBlackAbove = hasBlack }
            if app.isVisible != isSeen { app.isVisible = isSeen }
        }
    }
}

/// Opens the other windows for the model, which has no way of its own. Kept by whichever window is there.
struct OpensWindows: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    func body(content: Content) -> some View {
        content.onAppear {
            app.openWindow = { window in
                switch window { case .settings: openSettings(); case .main, .help, .mini: openWindow(id: window.rawValue) }
            }
        }
    }
}

/// What just happened, at the bottom of the page and above every panel.
private struct NoticeLayer: View {
    let isOver: Bool
    @Environment(AppModel.self) private var app
    var body: some View {
        Group { if isOver, app.panel == nil { NoticeLook(text: "Drop a music folder or a playlist file here").transition(.opacity) } else { NoticeView() } }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(beside)
            .animation(DS.Motion.still, value: isOver)
    }
    /// The strip and the customization menu, so that it stands in the middle of the page.
    private var beside: EdgeInsets {
        let gap = app.settings.choices.gapWidth, frame = app.frame, edge = app.edge
        func side(_ one: Edge) -> Double {
            (one == .top ? frame.top : frame.bottom) + DS.Space.n + (edge == one ? app.stripReach(edge) + gap : 0) + (app.menuIsOpen && app.menuEdge == one ? app.menuWidth + gap : 0)
        }
        return EdgeInsets(top: side(.top), leading: side(.left), bottom: side(.bottom) + lift, trailing: side(.right))
    }
    /// Above the one bar of karaoke, and above the line that tells what can be done inside a song.
    private var lift: Double {
        // In the middle of the tray, so that it covers no card.
        if app.cards.isEditing { return app.pageInset - DS.Space.n + (CardDesk.tray - DS.Size.touch) / 2 }
        return switch app.songView { case .karaoke: SongStage.barHeight; case .inside: DS.Size.touch + DS.Space.xs; case .equalizer, nil: 0 }
    }
}

/// One notice at a time: what just happened, with at most one thing to do about it.
struct NoticeView: View {
    var isSmall = false
    /// For the small windows: without the notice that stays while the folder is away.
    var isPassingOnly = false
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let notice = app.phones.request != nil || isPassingOnly && app.notice?.id == 0 ? nil : app.notice
        let way = isStill ? AnyTransition.opacity : .move(edge: isSmall ? .top : .bottom).combined(with: .opacity)
        ZStack(alignment: .bottom) {
            if let notice {
                NoticeLook(text: notice.text, isProblem: notice.isProblem, isSmall: isSmall, action: notice.action.map { action in (action.title, { app.pressNotice() }) }, more: isSmall ? nil : notice.more.map { more in (more.title, { app.pressNotice(\.more) }) },
                           close: notice.isProblem ? { app.dismissNotice() } : nil)
                    .id(notice.id).transition(way)
            }
        }
        .animation(notice == nil ? DS.Motion.noticeOut : DS.Motion.noticeIn, value: notice)
    }
}

/// A capsule as wide as its words, and wrapped if they are long.
struct NoticeLook: View {
    let text: String
    var isProblem = false, isSmall = false
    var action: (title: String, run: () -> Void)?
    var more: (title: String, run: () -> Void)?
    var close: (() -> Void)?
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    var body: some View {
        ViewThatFits(in: .horizontal) { line(wraps: false).fixedSize(); line(wraps: true) }.frame(maxWidth: 720).accessibilityElement(children: .contain)
    }
    private func line(wraps: Bool) -> some View {
        // A capsule around one line. Around several its ends would cut into the words.
        let shape = wraps ? RoundedRectangle(DS.Radius.row) : SwiftUI.RoundedRectangle(cornerRadius: height / 2, style: .circular)
        return HStack(spacing: isSmall ? DS.Space.s : DS.Space.m) {
            if isProblem { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Ink.warn).accessibilityLabel("Problem") }
            Text(text).font(isSmall ? DS.Font.small : DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(isSmall ? 2 : 3).padding(.vertical, isSmall ? 4 : 10)
            if let action {
                Button(action: action.run) { Text(action.title).font(isSmall ? DS.Font.small : DS.Font.strong).foregroundStyle(accentText).fixedSize().padding(.horizontal, DS.Space.m).frame(height: height - 8) }
                    .buttonStyle(PressStyle(shape: .capsule, reach: .reach(from: height - 8))).padding(.trailing, close == nil ? -DS.Space.m : 0)
            }
            if let more {
                Button(action: more.run) { Text(more.title).font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).fixedSize().padding(.horizontal, DS.Space.m).frame(height: height - 8) }
                    .buttonStyle(PressStyle(shape: .capsule, reach: .reach(from: height - 8))).padding(.leading, action == nil ? 0 : -DS.Space.m)
            }
            if let close {
                Button(action: close) { Image(systemName: "xmark").font(DS.Font.small).foregroundStyle(DS.Ink.secondary).frame(width: height - 8, height: height - 8) }
                    .buttonStyle(PressStyle(shape: .circle, reach: closeReach(beside: action != nil || more != nil))).accessibilityLabel("Close").padding(.leading, action == nil && more == nil ? 0 : -DS.Space.s).padding(.trailing, -DS.Space.m)
            }
        }
        .padding(.horizontal, isSmall ? DS.Space.n : 20).frame(minHeight: height).fixedSize(horizontal: false, vertical: true)
        .background(DS.Ink.solid, in: shape).overlay(shape.strokeBorder(DS.Ink.edge, lineWidth: 1)).shadow(color: .black.opacity(0.45), radius: 14, y: 8)
    }
    /// To the side it reaches only where no other button is.
    private func closeReach(beside hasAction: Bool) -> EdgeInsets {
        var reach = EdgeInsets.reach(from: height - 8)
        (reach.leading, reach.trailing) = hasAction ? (0, 2 * reach.top) : (reach.top, reach.top)
        return reach
    }
    private var height: Double { isSmall ? 36 : DS.Size.touch }
}

/// Where the strip will lie when it is let go.
private struct StripGoal: View {
    let edge: Edge
    /// Only its outline.
    var isLight = false
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    var body: some View {
        let shape = PieceShape(inner: nil)
        shape.fill(DS.Ink.solid.opacity(isLight ? 0 : 0.85)).overlay(shape.fill(scheme.accentColor.opacity(isLight ? 0 : 0.14))).overlay(shape.strokeBorder(scheme.accentColor, lineWidth: 3))
            .frame(width: edge.isUpright ? DS.Size.stripUpright : nil, height: edge.isUpright ? nil : DS.Size.strip)
            .padding(app.stripRoom(edge))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .top ? .top : edge == .bottom ? .bottom : edge == .left ? .leading : .trailing)
            .padding(app.frame).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The strip's outline lights up for a moment where it was put. As wide as the window, it can't grow as smaller pieces do.
private struct StripLight: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        StripGoal(edge: app.edge, isLight: true).keyframeAnimator(initialValue: 0.0, trigger: app.stripDocks) { $0.opacity($1) } keyframes: { _ in
            MoveKeyframe(1)
            CubicKeyframe(0, duration: Nudge.seconds)
        }
    }
}

private struct TopBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let isTight = app.pageWidth < 620
        // Two pieces of glass that come this close on their way flow into each other. At rest they are further apart, so nothing sticks.
        return GlassEffectContainer(spacing: isTight ? 0 : 12) {
            HStack(spacing: isTight ? 6 : 14) {
                SegmentBar(options: app.settings.choices.pageOrder.map { ($0, $0.title) }, // A view of the song belongs to Now Playing, wherever it was opened.
                           selected: app.songView == nil ? app.page : .nowPlaying, isSmall: isTight) { page in
                    let command: AppCommand = switch page { case .library: .showLibrary; case .playlists: .showPlaylists; case .nowPlaying: .showNowPlaying }
                    app.perform(command)
                }
                PillButton(symbol: "magnifyingglass") { app.perform(.commandSearch) }.accessibilityLabel("Search").tip("Search and commands", shortcut: app.key(of: .commandSearch)?.symbol)
                Spacer(minLength: 0)
                PillButton(title: app.pageWidth < 760 ? nil : "Queue", symbol: "list.bullet", isOn: app.queueIsShown && !app.equalizerIsOpen) { app.perform(.toggleQueue) }.disabled(app.equalizerIsOpen).accessibilityLabel("Queue").tip(app.equalizerIsOpen ? "The queue shows beside the library and Now Playing" : app.queueIsShown ? "Hide the queue" : "Show the queue", shortcut: app.key(of: .toggleQueue)?.symbol)
                if app.page == .nowPlaying, app.roomWidth > 1250 {
                    SegmentBar(options: CardLayout.allCases.map { ($0, $0.title) }, selected: app.settings.choices.layout) { new in withAnimation(DS.Motion.calm()) { app.settings.choices.layout = new } }
                        .accessibilityElement(children: .contain).accessibilityLabel("Layout").glassEffectTransition(.materialize)
                } else if let source = app.player.queue.source, let place = app.playingFrom, app.roomWidth > 1250 {
                    // Shortened here, because a limit on the pill itself leaves a place around it that doesn't answer.
                    let name = source.name.count > 30 ? source.name.prefix(28).trimmingCharacters(in: .whitespaces) + "…" : source.name
                    PillButton(title: "Playing from \(name)") { app.open(place) }.fixedSize().glassEffectTransition(.materialize).tip("Go to \(source.name)")
                }
                PillButton(symbol: "paintbrush.pointed.fill", isOn: app.panel == .appearance) { app.perform(.toggleAppearance) }.unavailable(app.cards.isEditing).accessibilityLabel("Appearance").tip(app.cards.isEditing ? "Finish editing the cards first" : "Appearance", shortcut: app.key(of: .toggleAppearance)?.symbol)
            }
            // What comes forms out of light as glass does, and the pieces beside it make room.
            .animation(isStill ? DS.Motion.still : DS.Motion.move, value: app.page)
        }
        .frame(height: DS.Size.topBar)
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
    }
}

extension AppModel {
    enum Dropped { case firstFolder, sameFolder, folder, playlists, other }
    func look(at url: URL) -> Dropped {
        guard url.isFileURL else { return .other }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            return ["xml", "plist", "m3u", "m3u8"].contains(url.pathExtension.lowercased()) ? .playlists : .other
        }
        switch folderStatus {
        case .notChosen: return .firstFolder
        case .ready(let old), .away(let old): return old.standardizedFileURL.path == url.standardizedFileURL.path ? .sameFolder : .folder
        }
    }
    /// The Open panel or the drop is the permission to read it.
    func use(folder url: URL) {
        do { try folder.choose(url) } catch { return say("SingBing couldn't open that folder.", isProblem: true) }
        Task { await openFolder(isAsked: true) }
    }
}
