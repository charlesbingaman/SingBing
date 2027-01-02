import AppKit
import Commands
import LivingColor
import Playback
import Shared
import SwiftUI

/// The Settings window. Every change counts at once, and every pane can go back to its defaults.
struct SettingsWindow: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general, library, playback, queue, appearance, touch, shortcuts, lookups, advanced
        var id: Self { self }
        var title: String {
            switch self {
            case .general: "General"; case .library: "Library"; case .playback: "Playback"; case .queue: "Queue"
            case .appearance: "Appearance"; case .touch: "Touch"; case .shortcuts: "Shortcuts"; case .lookups: "Online Lookups"; case .advanced: "Advanced"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"; case .library: "music.note.house"; case .playback: "play.circle"; case .queue: "list.bullet"
            case .appearance: "paintbrush.pointed.fill"; case .touch: "hand.tap"; case .shortcuts: "command"; case .lookups: "globe"; case .advanced: "wrench.and.screwdriver"
            }
        }
    }

    @SceneStorage("settingsPane") private var pane = Pane.general
    var body: some View { SettingsPanes(pane: $pane) }
}

/// Apart from the window, so that it can also be shown where there is no scene, as in tests.
struct SettingsPanes: View {
    @Binding var pane: SettingsWindow.Pane
    @Environment(AppModel.self) private var app
    @Environment(\.appearsActive) private var isInFront

    var body: some View {
        HStack(spacing: 0) {
            SideList(name: "Settings", groups: [(nil, SettingsWindow.Pane.allCases.map { SideItem(id: $0, title: $0.title, symbol: $0.symbol) })], chosen: $pane)
                .padding(.leading, DS.Space.s).padding(.top, WindowSize.top).padding(.bottom, DS.Space.s).frame(width: WindowSize.side)
            WindowPage(title: pane.title) { content }.id(pane)
        }
        // What a button here did is said here, not in the window behind.
        .overlay(alignment: .bottom) { if isInFront || !app.isVisible { NoticeView(isPassingOnly: true).padding(DS.Space.n) } }
        .phoneSheet()
        .ownWindow(.settings)
        .navigationTitle(pane.title)
        .frame(width: WindowSize.settings.width, height: WindowSize.settings.height)
    }

    @ViewBuilder private var content: some View {
        @Bindable var settings = app.settings
        switch pane {
        case .general: GeneralPane(choices: $settings.choices)
        case .library: LibraryPane(choices: $settings.choices)
        case .playback: PlaybackPane(choices: $settings.choices)
        case .queue: QueuePane(choices: $settings.choices)
        case .appearance: AppearancePane(choices: $settings.choices)
        case .touch: TouchPane(choices: $settings.choices)
        case .shortcuts: ShortcutsPane(choices: $settings.choices)
        case .lookups: LookupsPane(choices: $settings.choices)
        case .advanced: AdvancedPane(choices: $settings.choices)
        }
    }
}

// MARK: Shared pieces

/// The last row of a pane.
struct DefaultsRow: View {
    var isDefault = false
    let reset: () -> Void
    var body: some View { ActionButton(title: "Restore defaults", action: reset).disabled(isDefault).frame(maxWidth: .infinity, alignment: .trailing) }
}

/// Puts these fields back and leaves the others alone.
private func sameAsNew(_ choices: Choices, _ reset: (inout Choices) -> Void) -> Bool {
    var copy = choices
    reset(&copy)
    return copy == choices
}

// MARK: General

private struct GeneralPane: View {
    @Binding var choices: Choices

    var body: some View {
        WindowCard {
            ChoiceRow(title: "Start with", options: [(Page?.none, "Where I left off")] + choices.pageOrder.map { ($0, $0.title) }, selected: $choices.start, setsFirstApart: true)
        }
        WindowCard(title: "Pages", note: "The order of the pages in the top bar, from left to right.") {
            ForEach(Array(choices.pageOrder.enumerated()), id: \.element) { index, page in
                WindowRow(title: page.title) {
                    HStack(spacing: 0) {
                        SymbolButton(title: "Move earlier", symbol: "chevron.up") { move(index, by: -1) }.disabled(index == 0)
                        SymbolButton(title: "Move later", symbol: "chevron.down") { move(index, by: 1) }.disabled(index == choices.pageOrder.count - 1)
                    }
                    .padding(.trailing, -DS.Space.s)
                    .accessibilityElement(children: .contain).accessibilityLabel(page.title)
                }
            }
        }
        WindowCard(title: "Albums") {
            ChoiceRow(title: "Show albums as", options: [(.grid, "Covers"), (.list, "List")], selected: $choices.albumView)
            SliderRow(title: "Cover size", value: $choices.tileWidth, range: 110...280, stops: [Choices().tileWidth]) { "\(Int($0)) pt" }
        }
        WindowCard(title: "Now Playing") {
            ChoiceRow(title: "Layout", options: CardLayout.allCases.map { ($0, $0.title) }, selected: $choices.layout)
        }
        WindowCard {
            let isOff = Clicks.isOffInSystem
            SwitchRow(title: "Trackpad clicks", detail: isOff ? "Turned off in System Settings, Trackpad." : "A small tap in the trackpad at stops and ends.",
                      isOn: isOff ? .constant(false) : $choices.trackpadClicks).disabled(isOff)
        }
        DefaultsRow(isDefault: sameAsNew(choices, reset)) { reset(&choices) }
    }

    private func move(_ index: Int, by way: Int) { withAnimation(DS.Motion.calm()) { choices.pageOrder.swapAt(index, index + way) } }
    private func reset(_ c: inout Choices) {
        let new = Choices()
        (c.start, c.pageOrder, c.albumView, c.tileWidth, c.layout, c.trackpadClicks) = (new.start, new.pageOrder, new.albumView, new.tileWidth, new.layout, new.trackpadClicks)
    }
}

// MARK: Library

private struct LibraryPane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices
    @State private var refusal: String?

    private var root: URL? { if case .ready(let url) = app.folderStatus { url } else { nil } }
    private var isAway: Bool { if case .away = app.folderStatus { true } else { false } }
    private var place: String {
        switch app.folderStatus { case .ready(let url): url.path(percentEncoded: false); case .away(let url): "Out of reach: " + url.lastPathComponent; case .notChosen: "Not chosen" }
    }

    var body: some View {
        WindowCard(note: "SingBing only reads this folder. It never changes, moves or deletes a file in it.") {
            WindowRow(title: "Music folder", detail: place, isProblem: isAway) {
                if isAway { ActionButton(title: "Try again", why: "SingBing is looking already") { app.tryFolderAgain() }.disabled(app.isLookingForMusic) }
                ActionButton(title: "Choose…") { app.chooseFolder() }
            }
            ValueRow(title: "Songs", value: app.index.all.count.formatted())
            ValueRow(title: "Apple Music downloads", value: app.index.protected.formatted())
            ValueRow(title: "Needs review", value: app.index.needsReview.formatted())
            WindowRow(title: "New music") {
                if let reading = app.reading {
                    WorkBar(part: Double(reading.done) / Double(max(reading.total, 1))).frame(width: WindowSize.slider)
                } else {
                    ActionButton(title: app.isLookingForMusic ? "Looking…" : "Look now") { app.tryFolderAgain() }.disabled(root == nil || app.isLookingForMusic)
                }
            }
        }
        PhoneCard(choices: $choices)
        WindowCard(title: "Skipped folders", note: "Folders inside the music folder that don't hold songs. Logic's sounds and recording projects are always left out.") {
            ForEach(choices.skippedPaths.sorted(), id: \.self) { path in
                WindowRow(title: path) {
                    SymbolButton(title: "Stop skipping", symbol: "minus.circle", help: "Read this folder again") { choices.skippedPaths.remove(path) }.padding(.trailing, -DS.Space.s)
                }
            }
            ActionButton(title: "Skip a folder…") { skipFolder() }.disabled(root == nil).padding(.horizontal, DS.Space.n).padding(.vertical, DS.Space.s)
            if let refusal { Text(refusal).font(DS.Font.small).foregroundStyle(DS.Ink.warn).padding(.horizontal, DS.Space.n).padding(.bottom, DS.Space.s) }
        }
        DefaultsRow(isDefault: choices.skippedPaths.isEmpty) { choices.skippedPaths = [] }
    }

    private func skipFolder() {
        guard let root else { return }
        let panel = NSOpenPanel.dark()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, true)
        panel.directoryURL = root
        panel.prompt = "Skip"
        guard panel.runModal() == .OK else { return }
        let base = root.standardizedFileURL.path(percentEncoded: false)
        let start = base.hasSuffix("/") ? base : base + "/"
        refusal = nil
        for url in panel.urls {
            var path = url.standardizedFileURL.path(percentEncoded: false)
            while path.hasSuffix("/") { path.removeLast() }
            if path.hasPrefix(start) { choices.skippedPaths.insert(String(path.dropFirst(start.count))) } else {
                refusal = "“\(url.lastPathComponent)” isn't inside the music folder."
            }
        }
    }
}

// MARK: Playback

private struct PlaybackPane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices

    var body: some View {
        @Bindable var player = app.player
        WindowCard(note: "When the device in use is unplugged, the music pauses.") { ChoiceRow(title: "Play through", options: outputs, selected: $player.output) }
        WindowCard(note: "Turns loud songs down to the level of the others, for songs that carry a ReplayGain value. Never turns a song up. Counts from the next song on. Apple Music downloads play as they are.") {
            SwitchRow(title: "Even out loudness", isOn: $choices.isLeveling)
        }
        DefaultsRow(isDefault: !choices.isLeveling && player.output == nil) { choices.isLeveling = false; player.output = nil }
    }

    private var outputs: [(String?, String)] {
        let standard = app.devices.all.first { $0.id == app.devices.standard }.map { " (\($0.name))" } ?? ""
        var all = [(String?.none, "The Mac's choice" + standard)] + app.devices.all.map { ($0.id, $0.name) }
        // Chosen earlier and not connected now.
        if let chosen = app.player.output, !app.devices.all.contains(where: { $0.id == chosen }) { all.append((chosen, "Not connected")) }
        return all
    }
}

// MARK: Queue

private struct QueuePane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices

    private var shuffle: Binding<ShuffleMode> {
        Binding { app.player.queue.shuffle } set: { new in app.change { $0.setShuffle(new, position: $1) } }
    }
    private var repeating: Binding<RepeatMode> {
        Binding { app.player.queue.repeatMode } set: { new in app.player.edit { queue, _ in queue.repeatMode = new } }
    }

    var body: some View {
        WindowCard(title: "Order") {
            ChoiceRow(title: "Shuffle", options: [(.off, "Off"), (.songs, "Songs"), (.albums, "Whole albums"), (.spaced, "Songs, artists kept apart")], selected: shuffle)
            ChoiceRow(title: "Repeat", options: [(.off, "Off"), (.all, "All"), (.one, "This song")], selected: repeating)
        }
        WindowCard(title: "Show the queue beside") {
            ForEach(choices.pageOrder) { page in
                SwitchRow(title: page.title, isOn: Binding { choices.queueShown[page] ?? true } set: { choices.queueShown[page] = $0 })
            }
        }
        DefaultsRow(isDefault: choices.queueShown == Choices().queueShown && shuffle.wrappedValue == .off && repeating.wrappedValue == .off) {
            choices.queueShown = Choices().queueShown
            if shuffle.wrappedValue != .off { shuffle.wrappedValue = .off }
            repeating.wrappedValue = .off
        }
    }
}

// MARK: Appearance

/// The same choices as in the Appearance panel, in the same order.
private struct AppearancePane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var choices: Choices

    var body: some View {
        WindowCard(note: reduceMotion ? "Reduce Motion is on in System Settings, so the colors stand still whatever is chosen here." : nil) {
            WindowRow(title: "Visualizer") {
                SegmentBar(options: [(VisualizerStyle?.none, "Off")] + VisualizerStyle.allCases.map { ($0, $0.rawValue.capitalized) }, selected: choices.visualizer, isGlass: false, isSmall: true) { choices.visualizer = $0 }
            }
            if let album = app.now.track?.albumID.value {
                ChoiceRow(title: "Colors for this album", options: pairings, selected: Binding { choices.albumPairings[album] } set: { choices.albumPairings[album] = $0 }, setsFirstApart: true)
            }
            SwitchRow(title: "Automatic intensity", detail: "Each song sets how strong its colors are.", isOn: Binding { choices.songSetsEnergy } set: { _ in app.toggleAutoIntensity() })
            SliderRow(title: "Intensity", value: Binding { choices.songSetsEnergy ? app.intensity : choices.energy } set: { choices.hold($0) }, range: 0...1, stops: Preset.allCases.map(\.energy), hasEnds: false, isLoose: choices.songSetsEnergy) { value in Preset.allCases.first { abs($0.energy - value) < 0.005 }?.title ?? value.formatted(.percent.precision(.fractionLength(0))) }
        }
        WindowCard(title: "Layout") {
            ChoiceRow(title: "Now Playing", options: CardLayout.allCases.map { ($0, $0.title) }, selected: $choices.layout)
            ChoiceRow(title: "Control strip in a window", options: edges, selected: $choices.edge)
            ChoiceRow(title: "Control strip in full screen", options: edges, selected: $choices.fullScreenEdge)
            ChoiceRow(title: "Space between in a window", options: gaps, selected: $choices.windowGap)
            ChoiceRow(title: "Space between in full screen", options: Array(gaps.prefix(2)), selected: $choices.fullScreenGap)
            SliderRow(title: "Width", value: $choices.gapWidth, range: 8...24, stops: [Choices().gapWidth]) { "\(Int($0)) pt" }
        }
        WindowCard(title: "Color and glass") {
            ChoiceRow(title: "Colors for all music", options: pairings, selected: $choices.pairing, setsFirstApart: true)
            ChoiceRow(title: "Surfaces", options: [(.clear, "Clear glass"), (.frosted, "Frosted"), (.solid, "Solid")], selected: $choices.glass)
            SwitchRow(title: "Tinted background", isOn: $choices.tintedGround)
            SwitchRow(title: "Brighter highlights on screens that can show them", isOn: $choices.highlights)
            if !choices.albumPairings.isEmpty {
                ActionButton(title: "Forget the colors chosen for \(choices.albumPairings.count == 1 ? "one album" : "\(choices.albumPairings.count) albums")") { choices.albumPairings = [:] }.padding(.horizontal, DS.Space.n).padding(.vertical, DS.Space.s)
            }
        }
        WindowCard(title: "What moves the colors") {
            driver("Tempo", .tempo)
            driver("Beat", .beat)
            driver("Sections", .sections)
            driver("Loudness", .loudness)
            driver("Instruments", .instruments)
            driver("Song type", .songType)
        }
        DefaultsRow(isDefault: !choices.hasOwnLook) { app.resetLook(); app.sayWithUndo("Appearance reset") }
    }

    private var pairings: [(Pairing?, String)] { [(nil, "Auto")] + Pairing.allCases.map { ($0, "\($0.rawValue.capitalized): \(AppearancePanel.words($0))") } }
    private var edges: [(Edge, String)] { Edge.allCases.map { ($0, $0.rawValue.capitalized) } }
    private var gaps: [(GapStyle, String)] { [(.black, "Black"), (.scheme, "Song colors"), (.desktop, "Behind the app")] }
    private func driver(_ title: String, _ one: LivingInput.Drivers) -> some View {
        SwitchRow(title: title, isOn: Binding { choices.drivers.contains(one) } set: { choices.set(one, $0) })
    }
}

// MARK: Touch

private struct TouchPane: View {
    @Binding var choices: Choices

    var body: some View {
        WindowCard(note: "How far the volume moves for one swipe. Lower is finer, higher is faster.") {
            SliderRow(title: "Volume roller", value: $choices.volumeTravel, range: 0.5...2, stops: [Choices().volumeTravel]) { $0.formatted(.number.precision(.fractionLength(1))) + "×" }
        }
        WindowCard(note: "Gives songs in lists and in the queue more room for a finger.") { SwitchRow(title: "Taller rows", isOn: $choices.largeRows) }
        DefaultsRow(isDefault: choices.volumeTravel == Choices().volumeTravel && choices.largeRows == Choices().largeRows) {
            (choices.volumeTravel, choices.largeRows) = (Choices().volumeTravel, Choices().largeRows)
        }
    }
}

// MARK: Online lookups

private struct LookupsPane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices
    @Environment(\.asker) private var asker

    var body: some View {
        WindowCard(note: "These services cost nothing. Apple Music uses the subscription you have. To find something, SingBing sends them names from your music, such as the artist, album and title. It never sends sound or files.") {
            ForEach(WebService.allCases, id: \.self) { service in
                let (name, use) = Self.words(service)
                SwitchRow(title: name, detail: use, isOn: Binding { choices.services.contains(service) } set: { if $0 { choices.services.insert(service) } else { choices.services.remove(service) } })
            }
        }
        WindowCard(note: "Clears what was found, and SingBing looks again when it is needed. Covers and corrected tags stay.") {
            WindowRow(title: "Lyrics, credits and texts found so far") { ActionButton(title: "Clear…", action: ask) }
        }
        DefaultsRow(isDefault: choices.services == Choices().services) { choices.services = Choices().services }
    }

    private func ask() {
        asker?.ask("Clear everything that was found online?", "SingBing looks again when it is needed. Covers and corrected tags stay.", button: "Clear") {
            Task {
                do { try await app.lookups.forgetEverything(); app.say("Cleared") } catch { app.say("It couldn't be cleared.", isProblem: true) }
            }
        }
    }

    static func words(_ service: WebService) -> (String, String) {
        switch service {
        case .musicBrainz: ("MusicBrainz", "Missing song info and credits")
        case .coverArtArchive: ("Cover Art Archive", "Missing covers")
        case .lrclib: ("LRCLIB", "Lyrics")
        case .wikipedia: ("Wikipedia", "Texts about albums and artists")
        case .appleMusic: ("Apple Music", "Covers for your Apple Music albums")
        }
    }
}

// MARK: Advanced

private struct AdvancedPane: View {
    @Binding var choices: Choices
    @Environment(\.asker) private var asker

    var body: some View {
        WindowCard(title: "Album colors", note: "Another Color Pairing in the View menu picks colors for one album.") {
            ValueRow(title: "Albums with colors of their own", value: choices.albumPairings.count.formatted())
            WindowRow(title: "Go back to the colors chosen for all") { ActionButton(title: "Forget them") { choices.albumPairings = [:] }.disabled(choices.albumPairings.isEmpty) }
        }
        WindowCard(note: "Your music folder, playlists, favorites and queue stay.") {
            WindowRow(title: "All settings") {
                ActionButton(title: "Restore all defaults…") {
                    asker?.ask("Put every setting back to its default?", "Your music folder, playlists, favorites and queue stay.", button: "Restore all defaults") { choices = Choices() }
                }.disabled(choices == Choices())
            }
        }
    }
}
