import AppKit
import AppSecurity
import Commands
import MusicLibrary
import Shared
import SwiftUI

@main struct SingBingApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var launch = Launch()
    init() { SelectedText.takeOwnColor() }

    var body: some Scene {
        Window("SingBing", id: "main") {
            Group {
                if let app = launch.app { RootView().environment(app) } else { StartView(problem: launch.problem) }
            }
            .preferredColorScheme(.dark)
            .task { await launch.start(); delegate.app = launch.app }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1500, height: 960)
        .windowResizability(.contentMinSize)
        .commands { if let app = launch.app { AppMenus(app: app) } }

        Window("SingBing Mini Player", id: Windows.mini.rawValue) {
            if let app = launch.app { MiniPlayer().environment(app).preferredColorScheme(.dark) }
        }
        .windowStyle(.hiddenTitleBar).windowResizability(.contentSize).windowLevel(.floating).defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Window("SingBing Help", id: Windows.help.rawValue) {
            if let app = launch.app { HelpWindow().environment(app).preferredColorScheme(.dark) }
        }
        .windowStyle(.hiddenTitleBar).defaultSize(width: 940, height: 700).defaultLaunchBehavior(.suppressed).commandsRemoved()

        SwiftUI.Settings {
            if let app = launch.app { SettingsWindow().environment(app).preferredColorScheme(.dark) }
        }
        .windowStyle(.hiddenTitleBar)
    }
}

/// Makes the model. With --demo it uses a generated library in a temporary folder and never sees real music.
@MainActor @Observable final class Launch {
    private(set) var app: AppModel?
    private(set) var problem: String?

    func start() async {
        guard app == nil, problem == nil else { return }
        do {
            if CommandLine.arguments.contains("--demo") {
                let base = FileManager.default.temporaryDirectory.appending(path: "SingBing demo " + UUID().uuidString, directoryHint: .isDirectory)
                let music = base.appending(path: "Music", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
                try await Demo.makeLibrary(in: music)
                let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
                let folder = MusicFolder(storage: storage, bookmarks: DemoBookmarks())
                try folder.choose(music)
                app = try AppModel(storage: storage, folder: folder, isDemo: true)
            } else {
                let root = URL.applicationSupportDirectory.appending(path: "SingBing", directoryHint: .isDirectory)
                let storage = try Storage(root: root, neverInside: [])
                app = try AppModel(storage: storage, folder: MusicFolder(storage: storage), isDemo: false)
                app?.hints = .standard
            }
        } catch {
            AppModel.log.fault("Start: \(error, privacy: .private)")
            problem = "SingBing couldn't open its library. \(error.localizedDescription)"
        }
    }
}

/// The demo folder is the app's own, so no permission has to be kept for it.
struct DemoBookmarks: Bookmarking {
    func bookmark(for url: URL) throws -> Data { Data(url.path.utf8) }
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) { (URL(filePath: String(decoding: bookmark, as: UTF8.self), directoryHint: .isDirectory), false) }
    func start(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    func stop(_ url: URL) {}
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel? { didSet { keys = app.map(Keys.init) } }
    private var keys: Keys?

    func applicationWillTerminate(_ notification: Notification) { app?.quit() }
    /// The music goes on without the window, as in any player.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A click on the Dock's symbol brings the main window back, also when only the mini player is open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let app, app.openWindow != nil else { return true }
        app.showMain()
        return false
    }

    /// The Dock menu: the playing song and the three keys.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let app else { return nil }
        let menu = NSMenu(), can = app.commandContext
        menu.autoenablesItems = false
        if let track = app.player.current {
            for line in [track.title, track.artist] where !line.isEmpty { menu.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false }
            menu.addItem(.separator())
        }
        for (title, action, command) in [(app.player.isPlaying ? "Pause" : "Play", #selector(playPause), AppCommand.playPause), ("Next Song", #selector(next), .next), ("Previous Song", #selector(previous), .previous)] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            (item.target, item.isEnabled) = (self, can.isAvailable(command))
        }
        return menu
    }
    @objc private func playPause() { app?.perform(.playPause) }
    @objc private func next() { app?.perform(.next) }
    @objc private func previous() { app?.perform(.previous) }
}
