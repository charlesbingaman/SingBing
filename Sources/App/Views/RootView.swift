import AppKit
import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// The window: the page and the strip, two pieces with a gap between them.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let edge = app.edge, gap = app.settings.choices.gapWidth
        let layout = edge.isUpright ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
        ZStack {
            layout {
                if edge == .top || edge == .left { strip(edge) }
                beside(edge)
                if edge == .bottom || edge == .right { strip(edge) }
            }
            // In a window the color runs to the edge. The black frame belongs to full screen.
            .padding(app.isFullScreen ? gap : 0)
            .animation(isStill ? nil : DS.Motion.move, value: edge)
            overlays
            CarriedView()
            PopMenuLayer()
            TipLayer()
        }
        .showsLifted()
        .background { GapView(style: app.gap).contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .background(WindowWatcher(app: app))
        // A click on a song in a window behind others counts, as a click on a button does.
        .allowsWindowActivationEvents(true)
        .ignoresSafeArea()
        .coordinateSpace(.named("window"))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { app.windowSize = $0 }
        .frame(minWidth: 1080, minHeight: 700)
        .environment(\.scheme, app.now.scheme)
        .environment(\.glassStyle, app.settings.choices.glass)
        .environment(\.tips, .shared)
        .tint(app.now.scheme.accentColor)
        .onAppear {
            app.openWindow = { window in
                switch window { case .settings: openSettings(); case .help, .mini: openWindow(id: window.rawValue) }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.hasDirectoryPath else { return false }
            app.use(folder: url)
            return true
        }
    }

    private func strip(_ edge: Edge) -> some View {
        ControlStrip(edge: edge, isFramed: app.isFullScreen, lights: !app.isFullScreen && (edge == .top || edge == .left))
    }

    /// The page and, while it is open, the customization menu. The menu takes its width from the page and covers nothing.
    private func beside(_ edge: Edge) -> some View {
        HStack(spacing: app.settings.choices.gapWidth) {
            if app.menuIsOpen, app.menuEdge == .left { menu(edge) }
            page(edge)
            if app.menuIsOpen, app.menuEdge == .right { menu(edge) }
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
            PageGround()
            if !app.visualizerIsFull {
                VStack(spacing: DS.Space.l) {
                    TopBar().padding(.leading, !app.isFullScreen && (edge == .bottom || edge == .right) && !(app.menuIsOpen && app.menuEdge == .left) ? 60 : 0)
                    Group {
                        switch app.page {
                        case .nowPlaying: NowPlayingPage()
                        case .library, .playlists: if needsFolder { WelcomeView() } else { LibraryPage() }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(app.pageWidth < 620 ? DS.Space.n : DS.Space.l)
                .transition(.opacity)
            } else {
                // Only here: a double click that is waited for on the whole page makes every button on it answer late.
                Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) { app.perform(.fullScreenVisualizer) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(PieceShape(inner: app.isFullScreen ? nil : edge, beside: app.menuIsOpen ? app.menuEdge : nil))
        // At the bottom, where it covers neither the way back nor a page's title.
        .overlay(alignment: .bottom) { NoticeView().padding(.bottom, DS.Space.l) }
    }

    private var needsFolder: Bool {
        switch app.folderStatus { case .notChosen: true; case .away: app.index.all.isEmpty; case .ready: false }
    }

    @ViewBuilder private var overlays: some View {
        // The customization menu is no overlay. It stands beside the page.
        if let panel = app.panel, panel != .appearance {
            Color.black.opacity(0.45).onTapGesture { app.panel = nil }.transition(.opacity)
            Group {
                switch panel {
                case .search: SearchPanel().padding(.top, 140).frame(maxHeight: .infinity, alignment: .top)
                case .appearance: EmptyView()
                case .shortcuts: ShortcutsPanel()
                case .addToPlaylist(let songs): AddToPlaylistPanel(songs: songs)
                case .newPlaylist(let songs): NewPlaylistPanel(songs: songs)
                case .rename(let list): RenamePanel(list: list)
                case .importPlaylists: ImportPanel()
                }
            }
            .transition(isStill ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
        }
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
        if app.visualizerIsFull || (choices.visualizer != nil && !isCard) {
            Visualizer(input, style: choices.visualizer ?? .halftone, isBehindText: !app.visualizerIsFull) { [levels = app.levels] in levels.now() }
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
        case .desktop: if isOpaque { Color.black } else { DesktopFrost() }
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
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.willExitFullScreenNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didExitFullScreenNotification] {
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
            if app.isVisible != isSeen { app.isVisible = isSeen }
        }
    }
}

/// One line that comes and goes: what just happened, or why a song was skipped.
private struct NoticeView: View {
    @Environment(AppModel.self) private var app
    /// The problem that was on screen long enough.
    @State private var seen: Player.Problem?
    var body: some View {
        let problem = app.player.problem == seen ? nil : app.player.problem
        Group {
            if let problem {
                line("\(app.index[problem.track]?.title ?? "A song") was skipped. \(problem.reason)", "exclamationmark.triangle.fill", DS.Ink.error)
            } else if let notice = app.notice {
                line(notice, nil, DS.Ink.primary)
            } else if let reading = app.reading {
                line("Reading your music: \(reading.done.formatted()) of \(reading.total.formatted())", nil, DS.Ink.primary)
            }
        }
        .task(id: app.player.problem) {
            guard let now = app.player.problem, (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            seen = now
        }
        .animation(DS.Motion.move, value: app.notice).animation(DS.Motion.move, value: problem)
    }
    /// As wide as its words, and wrapped if they are long.
    private func line(_ text: String, _ symbol: String?, _ color: Color) -> some View {
        ViewThatFits(in: .horizontal) { words(text, symbol, color).fixedSize(); words(text, symbol, color) }
            .frame(maxWidth: 720)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
    private func words(_ text: String, _ symbol: String?, _ color: Color) -> some View {
        HStack(spacing: 10) {
            if let symbol { Image(systemName: symbol).foregroundStyle(color) }
            Text(text).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(3)
        }
        .padding(.horizontal, 20).padding(.vertical, 12).fixedSize(horizontal: false, vertical: true)
        // A capsule as long as it is one line. A larger radius than half the height would leave marks at the sides.
        .background(DS.Ink.solid, in: Self.shape).overlay(Self.shape.strokeBorder(DS.Ink.edge, lineWidth: 1))
    }
    private static let shape = SwiftUI.RoundedRectangle(cornerRadius: 21, style: .circular)
}

private struct TopBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    var body: some View {
        let isTight = app.pageWidth < 620
        return GlassEffectContainer(spacing: 0) {
            HStack(spacing: isTight ? 6 : 14) {
                SegmentBar(options: app.settings.choices.pageOrder.map { ($0, $0.title) }, selected: app.page, isSmall: isTight) { page in
                    let command: AppCommand = switch page { case .library: .showLibrary; case .playlists: .showPlaylists; case .nowPlaying: .showNowPlaying }
                    app.perform(command)
                }
                PillButton(symbol: "magnifyingglass") { app.perform(.commandSearch) }.accessibilityLabel("Search").tip("Search and commands (⌘K)")
                Spacer(minLength: 0)
                PillButton(title: app.pageWidth < 760 ? nil : "Queue", symbol: "list.bullet", isOn: app.queueIsShown) { app.perform(.toggleQueue) }.accessibilityLabel("Queue").tip("Show or hide the queue (Q)")
                if app.page == .nowPlaying, app.roomWidth > 1250 {
                    SegmentBar(options: CardLayout.allCases.map { ($0, $0.title) }, selected: app.settings.choices.layout) { new in withAnimation(DS.Motion.move) { app.settings.choices.layout = new } }
                        .accessibilityLabel("Layout")
                } else if let source = app.player.queue.source, app.roomWidth > 1250 {
                    PillButton(title: "Playing from \(source.name)") { app.openSource() }.frame(maxWidth: 340).fixedSize(horizontal: true, vertical: false)
                }
                PillButton(symbol: "paintbrush.pointed.fill", isOn: app.panel == .appearance) { app.perform(.toggleAppearance) }.accessibilityLabel("Appearance").tip("Appearance (\(app.key(of: .toggleAppearance)?.symbol ?? ""))")
            }
        }
        .frame(height: DS.Size.topBar)
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
    }
}

extension AppModel {
    func openSource() {
        guard let source = player.queue.source else { return }
        switch source.kind {
        case .album: if let track = player.current { open(.album(track.albumID)) }
        case .artist: open(.artist(source.name))
        case .genre: open(.genre(source.name))
        case .composer: open(.composer(source.name))
        case .playlist: if let id = UUID(uuidString: source.key) { open(.playlist(PlaylistID(id))) }
        case .search, .songs: open(.section(.songs))
        }
    }
    func use(folder url: URL) {
        do { try folder.choose(url) } catch { return say("SingBing couldn't open that folder.") }
        Task { await openFolder() }
    }
}
