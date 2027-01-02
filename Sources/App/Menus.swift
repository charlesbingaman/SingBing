import Commands
import MusicLibrary
import SwiftUI

/// The menu bar, drawn from the one list of commands.
struct AppMenus: SwiftUI.Commands {
    let app: AppModel

    var body: some SwiftUI.Commands {
        // An app with a single window has no File menu, so the folder and new playlists are in Library.
        CommandGroup(after: .appSettings) { MenuItems(app: app, groups: [[.trackpadClicks]]) }
        CommandGroup(replacing: .undoRedo) { MenuItems(app: app, groups: [[.undoQueue, .redoQueue], [.clearUpNext]]) }
        CommandGroup(after: .textEditing) { MenuItems(app: app, groups: [[.commandSearch]]) }
        CommandGroup(before: .toolbar) {
            MenuItems(app: app, groups: [[.showLibrary, .showPlaylists, .showNowPlaying], [.goBack, .goForward], [.toggleQueue, .toggleAppearance], [.equalizer, .equalizerMono, .karaoke, .insideTheSong]])
            Menu("Layout") { MenuItems(app: app, groups: [[.layoutReading, .layoutStage, .layoutParty]]) }
            MenuItems(app: app, groups: [[.editCards, .originalCards]])
            Menu("Visualizer") { MenuItems(app: app, groups: [[.visualizerOff, .visualizerHalftone, .visualizerRibbons, .visualizerContour, .visualizerStrings], [.fullScreenVisualizer]]) }
            Menu("Colors") { MenuItems(app: app, groups: [[.intensityAuto], [.presetCalm, .presetStandard, .presetVivid, .presetStill], [.anotherPairing]]) }
            Menu("Control Strip") { MenuItems(app: app, groups: [[.stripBottom, .stripTop, .stripLeft, .stripRight]]) }
            Divider()
        }
        CommandMenu("Controls") {
            MenuItems(app: app, groups: [[.playPause, .next, .previous, .back10, .forward10, .playAlbumAgain], [.volumeUp, .volumeDown, .mute]])
            Divider()
            Menu("Shuffle") { MenuItems(app: app, groups: [[.shuffleOff, .shuffleSongs, .shuffleAlbums, .shuffleSpaced]]) }
            Menu("Repeat") { MenuItems(app: app, groups: [[.repeatOff, .repeatAll, .repeatOne]]) }
            MenuItems(app: app, groups: [[.stopAfterSong, .stopAfterAlbum]])
            Divider()
            Menu("Sleep Timer") { MenuItems(app: app, groups: [[.sleep15, .sleep30, .sleep60], [.sleepOff]]) }
            OutputMenu(app: app)
        }
        CommandMenu("Library") {
            MenuItems(app: app, groups: [[.newPlaylist, .importPlaylists]])
            PlaylistMenu(app: app)
            Divider()
            Menu("Go To") { ForEach(LibrarySection.main + LibrarySection.shelves, id: \.self) { one in Button(one.title) { app.open(.section(one)) } } }
            Menu("Show") { MenuItems(app: app, groups: [[.showAllMusic, .showLocalOnly, .showAppleMusicOnly]]) }
            Divider()
            MenuItems(app: app, groups: [[.favorite, .addToPlaylist], [.goToAlbum, .goToArtist], [.rescan, .chooseFolder]])
        }
        CommandGroup(before: .windowArrangement) { MenuItems(app: app, groups: [[.miniPlayer]]) }
        CommandGroup(replacing: .help) { MenuItems(app: app, groups: [[.help, .allShortcuts], [.errorLog]]) }
    }
}

/// For the playlist that is open.
private struct PlaylistMenu: View {
    let app: AppModel
    var body: some View {
        let list = app.page == .playlists ? app.browser.openPlaylist.flatMap { id in app.browser.playlists.first { $0.id == id } } : nil
        Button("Rename Playlist…") { if let list { app.show(.rename(list)) } }.disabled(list == nil || list?.isAppleMusic == true)
        Button(list?.isAppleMusic == true ? "Remove from SingBing" : "Delete Playlist") { if let list { app.delete(list) } }.disabled(list == nil)
        Menu("Sort Playlist By") {
            ForEach(PlaylistSort.allCases, id: \.self) { one in
                Toggle(one.title, isOn: Binding { list?.sort == one } set: { _ in if let list { app.sort(list, by: one, descending: one.startsDescending) } })
            }
        }.disabled(list == nil)
    }
}

struct OutputMenu: View {
    let app: AppModel
    var body: some View {
        Menu("Play Through") {
            Toggle("The Mac's Choice", isOn: Binding { app.player.output == nil } set: { _ in app.player.output = nil })
            Divider()
            ForEach(app.devices.all) { device in
                Toggle(device.name, isOn: Binding { app.player.output == device.id } set: { _ in app.player.output = device.id })
            }
        }
    }
}

struct MenuItems: View {
    let app: AppModel
    let groups: [[AppCommand]]
    var body: some View {
        let context = app.commandContext
        ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
            if i > 0 { Divider() }
            ForEach(group) { command in
                let key = app.key(of: command)
                Group {
                    if context.isActive(command), !Self.renamed.contains(command) {
                        Toggle(context.title(of: command), isOn: Binding { true } set: { _ in app.perform(command) })
                    } else {
                        Button(context.title(of: command)) { app.perform(command) }
                    }
                }
                // Keys without Command are answered by Keys, so that text fields still get them.
                .keyboardShortcut(key.flatMap { $0.yieldsToTyping ? nil : $0.shortcut })
                .disabled(!context.isAvailable(command))
            }
        }
    }
    /// Their titles say already what is on.
    static let renamed: Set<AppCommand> = [.toggleQueue, .toggleAppearance, .editCards, .equalizer, .karaoke, .insideTheSong, .mute, .favorite, .fullScreenVisualizer, .miniPlayer, .trackpadClicks]
}

extension AppModel {
    /// The same commands for a menu inside the window.
    func popItems(_ groups: [[AppCommand]]) -> [PopItem] {
        let context = commandContext
        return Array(groups.map { group in
            group.map { command in
                PopItem(context.title(of: command), shortcut: key(of: command)?.symbol, isDisabled: !context.isAvailable(command), isChecked: context.isActive(command) && !MenuItems.renamed.contains(command)) { [weak self] in self?.perform(command) }
            }
        }.joined(separator: [.divider]))
    }
}

extension KeyPress {
    var shortcut: KeyboardShortcut? {
        let equivalent: KeyEquivalent = switch key {
        case .character(let c): KeyEquivalent(c.first ?? " ")
        case .space: .space
        case .left: .leftArrow
        case .right: .rightArrow
        case .up: .upArrow
        case .down: .downArrow
        case .enter: .return
        case .escape: .escape
        case .tab: .tab
        case .delete: .delete
        }
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: flags)
    }
}
