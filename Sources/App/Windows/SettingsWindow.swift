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
            case .appearance: "paintpalette"; case .touch: "hand.tap"; case .shortcuts: "command"; case .lookups: "globe"; case .advanced: "wrench.and.screwdriver"
            }
        }
    }

    @Environment(AppModel.self) private var app
    @SceneStorage("settingsPane") private var pane = Pane.general

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(Pane.allCases, selection: Binding { pane } set: { if let new = $0 { pane = new } }) { pane in
                Label(pane.title, systemImage: pane.symbol)
            }
            .navigationSplitViewColumnWidth(200)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form { content }
                .formStyle(.grouped)
                .navigationTitle(pane.title)
        }
        .frame(width: 780, height: 600)
        .tint(app.now.scheme.accentColor)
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
    var body: some View {
        SwiftUI.Section {
            HStack {
                Spacer()
                Button("Restore Defaults", action: reset).disabled(isDefault)
            }
        }
    }
}

private struct PartSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let text: (Double) -> String
    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range) { Text(title) }.labelsHidden()
                Text(text(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            }
        }
    }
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
        SwiftUI.Section {
            Picker("Start with", selection: $choices.startPage) { ForEach(choices.pageOrder) { Text($0.title).tag($0) } }
        }
        SwiftUI.Section {
            ForEach(Array(choices.pageOrder.enumerated()), id: \.element) { index, page in
                LabeledContent(page.title) {
                    HStack {
                        Button("Move Earlier", systemImage: "chevron.up") { choices.pageOrder.swapAt(index, index - 1) }
                            .disabled(index == 0)
                        Button("Move Later", systemImage: "chevron.down") { choices.pageOrder.swapAt(index, index + 1) }
                            .disabled(index == choices.pageOrder.count - 1)
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(page.title)
                }
            }
        } header: { Text("Pages") } footer: { Text("The order of the pages in the top bar, from left to right.") }
        SwiftUI.Section("Albums") {
            Picker("Show albums as", selection: $choices.albumView) {
                Text("Covers").tag(AlbumView.grid)
                Text("List").tag(AlbumView.list)
            }
            PartSlider(title: "Cover size", value: $choices.tileWidth, range: 110...280) { "\(Int($0)) pt" }
        }
        SwiftUI.Section("Now Playing") {
            Picker("Layout", selection: $choices.layout) {
                Text("Reading").tag(CardLayout.reading)
                Text("Stage").tag(CardLayout.stage)
                Text("Party").tag(CardLayout.party)
            }
        }
        DefaultsRow(isDefault: sameAsNew(choices, reset)) { reset(&choices) }
    }

    private func reset(_ c: inout Choices) {
        let new = Choices()
        (c.startPage, c.pageOrder, c.albumView, c.tileWidth, c.layout) = (new.startPage, new.pageOrder, new.albumView, new.tileWidth, new.layout)
    }
}

// MARK: Library

private struct LibraryPane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices
    @State private var refusal: String?

    private var root: URL? { if case .ready(let url) = app.folderStatus { url } else { nil } }

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Music folder") {
                HStack {
                    switch app.folderStatus {
                    case .ready(let url): Text(url.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle).help(url.path(percentEncoded: false))
                    case .away(let url): Text("Out of reach: " + url.lastPathComponent).foregroundStyle(.orange)
                    case .notChosen: Text("Not chosen")
                    }
                    Button("Choose…") { app.chooseFolder() }
                }
            }
            LabeledContent("Songs", value: app.index.all.count.formatted())
            LabeledContent("Apple Music downloads", value: app.index.protected.formatted())
            LabeledContent("Needs review", value: app.index.needsReview.formatted())
            LabeledContent("New music") {
                if let reading = app.reading {
                    ProgressView(value: Double(reading.done), total: Double(max(reading.total, 1))).frame(width: 180)
                } else {
                    Button("Look Now") { rescan() }.disabled(root == nil)
                }
            }
        } footer: { Text("SingBing only reads this folder. It never changes, moves or deletes a file in it.") }
        SwiftUI.Section {
            ForEach(choices.skippedPaths.sorted(), id: \.self) { path in
                LabeledContent(path) {
                    Button("Stop Skipping", systemImage: "minus.circle") { choices.skippedPaths.remove(path) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Read this folder again")
                }
            }
            Button("Skip a Folder…") { skipFolder() }.disabled(root == nil)
            if let refusal { Text(refusal).foregroundStyle(.orange) }
        } header: { Text("Skipped folders") } footer: {
            Text("Folders inside the music folder that don't hold songs. Logic's sounds and recording projects are always left out.")
        }
        DefaultsRow(isDefault: choices.skippedPaths.isEmpty) { choices.skippedPaths = [] }
    }

    private func rescan() {
        Task { do { try await app.rescan() } catch { app.say("The music folder couldn't be read.") } }
    }

    private func skipFolder() {
        guard let root else { return }
        let panel = NSOpenPanel()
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
        SwiftUI.Section {
            Picker("Play through", selection: $player.output) {
                Text("The Mac's choice" + (app.devices.all.first { $0.id == app.devices.standard }.map { " (\($0.name))" } ?? "")).tag(String?.none)
                ForEach(app.devices.all) { Text($0.name).tag(String?.some($0.id)) }
                // Chosen earlier and not connected now.
                if let chosen = player.output, !app.devices.all.contains(where: { $0.id == chosen }) { Text("Not connected").tag(String?.some(chosen)) }
            }
        } footer: { Text("When the device in use is unplugged, the music pauses.") }
        SwiftUI.Section {
            Toggle("Even out loudness", isOn: $choices.isLeveling)
        } footer: {
            Text("Turns loud songs down to the level of the others, for songs that carry a ReplayGain value. Never turns a song up. Counts from the next song on. Apple Music downloads play as they are.")
        }
        DefaultsRow(isDefault: !choices.isLeveling && player.output == nil) { choices.isLeveling = false; player.output = nil }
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
        SwiftUI.Section("Order") {
            Picker("Shuffle", selection: shuffle) {
                Text("Off").tag(ShuffleMode.off)
                Text("Songs").tag(ShuffleMode.songs)
                Text("Whole albums").tag(ShuffleMode.albums)
                Text("Songs, artists kept apart").tag(ShuffleMode.spaced)
            }
            Picker("Repeat", selection: repeating) {
                Text("Off").tag(RepeatMode.off)
                Text("All").tag(RepeatMode.all)
                Text("This song").tag(RepeatMode.one)
            }
        }
        SwiftUI.Section("Show the queue beside") {
            ForEach(choices.pageOrder) { page in
                Toggle(page.title, isOn: Binding { choices.queueShown[page] ?? true } set: { choices.queueShown[page] = $0 })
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

private struct AppearancePane: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var choices: Choices

    /// Nil once something was changed by hand.
    private var preset: Binding<Preset?> {
        Binding {
            var copy = choices
            copy.use(choices.preset)
            return copy == choices ? choices.preset : nil
        } set: { if let new = $0 { choices.use(new) } }
    }

    var body: some View {
        SwiftUI.Section {
            Picker("Preset", selection: preset) {
                Text("Calm").tag(Preset?.some(.calm))
                Text("Standard").tag(Preset?.some(.standard))
                Text("Vivid").tag(Preset?.some(.vivid))
                Text("Still").tag(Preset?.some(.still))
                if preset.wrappedValue == nil { Text("My own").tag(Preset?.none) }
            }
            .pickerStyle(.segmented)
        } footer: { if reduceMotion { Text("Reduce Motion is on in System Settings, so the colors stand still whatever is chosen here.") } }
        SwiftUI.Section("Color") {
            Picker("Pairing", selection: $choices.pairing) {
                Text("Fitting the cover").tag(Pairing?.none)
                Divider()
                ForEach(Pairing.allCases, id: \.self) { Text($0.rawValue.capitalized + ": " + Self.words($0)).tag(Pairing?.some($0)) }
            }
            PartSlider(title: "Strength", value: $choices.strength, range: 0...1) { $0.formatted(.percent.precision(.fractionLength(0))) }
            Toggle("Tinted ground instead of pure black", isOn: $choices.tintedGround)
            Toggle("Brighter highlights on screens that can show them", isOn: $choices.highlights)
            Picker("Glass", selection: $choices.glass) {
                Text("Clear").tag(GlassStyle.clear)
                Text("Frosted").tag(GlassStyle.frosted)
                Text("Solid").tag(GlassStyle.solid)
            }
        }
        SwiftUI.Section("Movement follows") {
            driver("Tempo", .tempo)
            driver("Beat", .beat)
            driver("Sections of the song", .sections)
            driver("Loudness", .loudness)
            driver("Instruments", .instruments)
            driver("Kind of music", .songType)
            PartSlider(title: "Speed", value: $choices.speed, range: 0...1) { $0.formatted(.percent.precision(.fractionLength(0))) }
        }
        SwiftUI.Section("Visualizer") {
            Picker("Style", selection: $choices.visualizer) {
                Text("Off").tag(VisualizerStyle?.none)
                ForEach(VisualizerStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(VisualizerStyle?.some($0)) }
            }
            Picker("Place", selection: $choices.visualizerPlace) {
                Text("Behind everything").tag(VisualizerPlace.behind)
                Text("On the stage").tag(VisualizerPlace.stage)
            }
            .disabled(choices.visualizer == nil)
        }
        SwiftUI.Section("Control strip") {
            edge("In a window", $choices.edge)
            edge("In full screen", $choices.fullScreenEdge)
        }
        SwiftUI.Section("Space between elements") {
            gap("In a window", $choices.windowGap)
            gap("In full screen", $choices.fullScreenGap)
            PartSlider(title: "Width", value: $choices.gapWidth, range: 8...24) { "\(Int($0)) pt" }
        }
        DefaultsRow(isDefault: sameAsNew(choices, reset)) { reset(&choices) }
    }

    private func driver(_ title: String, _ one: LivingInput.Drivers) -> some View {
        Toggle(title, isOn: Binding { choices.drivers.contains(one) } set: { if $0 { choices.drivers.insert(one) } else { choices.drivers.remove(one) } })
    }
    private func edge(_ title: String, _ value: Binding<Edge>) -> some View {
        Picker(title, selection: value) {
            Text("Bottom").tag(Edge.bottom)
            Text("Top").tag(Edge.top)
            Text("Left").tag(Edge.left)
            Text("Right").tag(Edge.right)
        }
    }
    private func gap(_ title: String, _ value: Binding<GapStyle>) -> some View {
        Picker(title, selection: value) {
            Text("Pure black").tag(GapStyle.black)
            Text("Frosted in the song's colors").tag(GapStyle.scheme)
            Text("Frosted over what is behind").tag(GapStyle.desktop)
        }
    }

    static func words(_ pairing: Pairing) -> String {
        switch pairing {
        case .echo: "the cover's own colors and a neighbor"
        case .counterpoint: "one deep color and its opposite"
        case .ember: "graphite and one vivid accent"
        case .lift: "dull colors turned into jewels"
        case .mediate: "one loud color, the others calmed"
        case .shade: "a faint tint, deepened"
        case .anchor: "the two largest colors"
        case .invent: "from the genre, tempo and name"
        }
    }

    private func reset(_ c: inout Choices) {
        let new = Choices()
        (c.preset, c.pairing, c.tintedGround, c.drivers, c.strength, c.speed) = (new.preset, new.pairing, new.tintedGround, new.drivers, new.strength, new.speed)
        (c.visualizer, c.visualizerPlace, c.highlights, c.glass) = (new.visualizer, new.visualizerPlace, new.highlights, new.glass)
        (c.edge, c.fullScreenEdge, c.fullScreenGap, c.windowGap, c.gapWidth) = (new.edge, new.fullScreenEdge, new.fullScreenGap, new.windowGap, new.gapWidth)
    }
}

// MARK: Touch

private struct TouchPane: View {
    @Binding var choices: Choices

    var body: some View {
        SwiftUI.Section {
            PartSlider(title: "Volume roller", value: $choices.volumeTravel, range: 0.5...2) { $0.formatted(.number.precision(.fractionLength(1))) + "×" }
        } footer: { Text("How far the volume moves for one swipe. Lower is finer, higher is faster.") }
        SwiftUI.Section {
            Toggle("Taller rows", isOn: $choices.largeRows)
        } footer: { Text("Gives songs in lists and in the queue more room for a finger.") }
        DefaultsRow(isDefault: choices.volumeTravel == Choices().volumeTravel && choices.largeRows == Choices().largeRows) {
            (choices.volumeTravel, choices.largeRows) = (Choices().volumeTravel, Choices().largeRows)
        }
    }
}

// MARK: Online lookups

private struct LookupsPane: View {
    @Environment(AppModel.self) private var app
    @Binding var choices: Choices
    @State private var isAsking = false

    var body: some View {
        SwiftUI.Section {
            ForEach(WebService.allCases, id: \.self) { service in
                Toggle(isOn: Binding { choices.services.contains(service) } set: { if $0 { choices.services.insert(service) } else { choices.services.remove(service) } }) {
                    let (name, use) = Self.words(service)
                    Text(name)
                    Text(use)
                }
            }
        } footer: {
            Text("These services are free and need no account. To find something, SingBing sends them names from your music, such as the artist, album and title. It never sends sound or files.")
        }
        SwiftUI.Section {
            LabeledContent("Lyrics, credits and texts found so far") {
                Button("Clear…") { isAsking = true }
            }
        } footer: { Text("Clears what was found, and SingBing looks again when it is needed. Covers and corrected tags stay.") }
        .confirmationDialog("Clear everything that was found online?", isPresented: $isAsking) {
            Button("Clear", role: .destructive) {
                Task {
                    do { try await app.lookups.forgetEverything(); app.say("Cleared") } catch { app.say("It couldn't be cleared.") }
                }
            }
        }
        DefaultsRow(isDefault: choices.services == Choices().services) { choices.services = Choices().services }
    }

    static func words(_ service: WebService) -> (String, String) {
        switch service {
        case .musicBrainz: ("MusicBrainz", "Missing song info and credits")
        case .coverArtArchive: ("Cover Art Archive", "Missing covers")
        case .lrclib: ("LRCLIB", "Lyrics")
        case .wikipedia: ("Wikipedia", "Texts about albums and artists")
        }
    }
}

// MARK: Advanced

private struct AdvancedPane: View {
    @Binding var choices: Choices
    @State private var isAsking = false

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Albums with colors of their own", value: choices.albumPairings.count.formatted())
            LabeledContent("Go back to the colors chosen for all") {
                Button("Forget Them") { choices.albumPairings = [:] }.disabled(choices.albumPairings.isEmpty)
            }
        } header: { Text("Album colors") } footer: { Text("Another Color Pairing in the View menu picks colors for one album.") }
        SwiftUI.Section {
            LabeledContent("All settings") {
                Button("Restore All Defaults…") { isAsking = true }.disabled(choices == Choices())
            }
        } footer: { Text("Your music folder, playlists, favorites and queue stay.") }
        .confirmationDialog("Put every setting back to its default?", isPresented: $isAsking) {
            Button("Restore All Defaults", role: .destructive) { choices = Choices() }
        }
    }
}
