import Commands
import Foundation
import LivingColor
import Observation
import MusicLibrary
import Shared

enum Page: String, Codable, CaseIterable, Identifiable {
    case library, playlists, nowPlaying
    var id: Self { self }
    var title: String { switch self { case .library: "Library"; case .playlists: "Playlists"; case .nowPlaying: "Now Playing" } }
}
enum Edge: String, Codable, CaseIterable { case bottom, top, left, right; var isUpright: Bool { self == .left || self == .right } }
enum CardLayout: String, Codable, CaseIterable {
    /// Called Default. The name in the code is the one that is saved.
    case reading, stage, party
    var title: String { self == .reading ? "Default" : rawValue.capitalized }
}
enum GapStyle: String, Codable, CaseIterable { case black, scheme, desktop }
enum GlassStyle: String, Codable, CaseIterable { case clear, frosted, solid }
enum Preset: String, Codable, CaseIterable {
    case still, calm, standard, vivid
    var title: String { rawValue.capitalized }
    var energy: Double { switch self { case .still: 0; case .calm: 0.35; case .standard: 0.55; case .vivid: 0.9 } }
}
enum AlbumView: String, Codable, CaseIterable { case grid, list }

/// Everything the person can choose. Kept as one file in the app's own storage.
struct Choices: Codable, Equatable {
    // Appearance
    /// How much the colors move and follow the music, 0 to 1. The presets are four places on it.
    var energy = 0.55
    /// Each song decides instead, and `energy` keeps what the person had before.
    var songSetsEnergy = false
    /// Nil lets SingBing choose by the kind of cover.
    var pairing: Pairing?
    /// Chosen for one album, by its id.
    var albumPairings: [String: Pairing] = [:]
    var tintedGround = false
    /// What was switched by hand, and how. The rest follows the energy.
    var handSet = LivingInput.Drivers()
    var handOn = LivingInput.Drivers()
    var visualizer: VisualizerStyle?
    var highlights = true
    var glass = GlassStyle.clear
    /// The part of the Appearance panel called More.
    var showsMore = true
    // Layout
    var pageOrder = Page.allCases
    var layout = CardLayout.reading
    /// The cards of Now Playing, where somebody can arrange them.
    var cards = CardBoard.original
    var edge = Edge.bottom
    var fullScreenEdge = Edge.bottom
    var fullScreenGap = GapStyle.black
    var windowGap = GapStyle.desktop
    var gapWidth = 14.0
    var queueShown: [Page: Bool] = [.library: true, .playlists: true, .nowPlaying: true]
    var albumView = AlbumView.grid
    var tileWidth = 160.0
    /// Local files, Apple Music downloads or both in the library.
    var origin = TrackOrigin.all
    // Touch and keys
    /// How far the roller goes for one swipe, 0.5 to 2.
    var volumeTravel = 1.0
    /// Taller rows for fingers.
    var largeRows = false
    /// A tap in the trackpad at stops and ends.
    var trackpadClicks = true
    /// Shortcuts the person changed. Nil means none.
    var keys: [AppCommand: KeyPress?] = [:]
    /// The page the app opens with. Nil goes on where it was left.
    var start: Page?
    // Playback
    var isLeveling = false
    // The iPhone
    /// Off until the person turns it on. Nothing listens before that.
    var sharesWithPhone = false
    var phoneHearsAppleNames = true
    var phoneEditsPlaylists = true
    // Library and lookups
    var services = Set(WebService.allCases)
    /// The services there were when this was saved. One that is new since then starts switched on.
    private var knownServices = Set(WebService.allCases)
    /// Folders, from the music folder on, that are left out.
    var skippedPaths: Set<String> = []

    init() {}
    private enum OldKeys: CodingKey { case startPage }

    /// A setting that an older version didn't have, or that can't be read, gets its default. The others stay.
    init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func take<V: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Choices, V>) {
            if let value = try? c.decode(V.self, forKey: key) { self[keyPath: path] = value }
        }
        take(.energy, \.energy); take(.songSetsEnergy, \.songSetsEnergy); take(.pairing, \.pairing); take(.albumPairings, \.albumPairings); take(.tintedGround, \.tintedGround)
        take(.handSet, \.handSet); take(.handOn, \.handOn); take(.showsMore, \.showsMore); take(.visualizer, \.visualizer)
        take(.highlights, \.highlights); take(.glass, \.glass)
        take(.pageOrder, \.pageOrder); take(.layout, \.layout); take(.cards, \.cards); take(.edge, \.edge); take(.fullScreenEdge, \.fullScreenEdge)
        take(.fullScreenGap, \.fullScreenGap); take(.windowGap, \.windowGap); take(.gapWidth, \.gapWidth); take(.queueShown, \.queueShown)
        take(.albumView, \.albumView); take(.tileWidth, \.tileWidth); take(.isLeveling, \.isLeveling); take(.services, \.services); take(.skippedPaths, \.skippedPaths)
        take(.volumeTravel, \.volumeTravel); take(.largeRows, \.largeRows); take(.trackpadClicks, \.trackpadClicks); take(.keys, \.keys); take(.start, \.start); take(.origin, \.origin)
        take(.sharesWithPhone, \.sharesWithPhone); take(.phoneHearsAppleNames, \.phoneHearsAppleNames); take(.phoneEditsPlaylists, \.phoneEditsPlaylists)
        // Once it was always a page, and Library was only what nobody had changed.
        if let old = try? decoder.container(keyedBy: OldKeys.self).decode(Page.self, forKey: .startPage), old != .library { start = old }
        let known = (try? c.decode(Set<WebService>.self, forKey: .knownServices)) ?? [.musicBrainz, .coverArtArchive, .lrclib, .wikipedia]
        services.formUnion(knownServices.subtracting(known))
        volumeTravel = min(max(volumeTravel, 0.5), 2)
        if Set(pageOrder) != Set(Page.allCases) || pageOrder.count != Page.allCases.count { pageOrder = Page.allCases }
        energy = min(max(energy, 0), 1)
        gapWidth = min(max(gapWidth, 8), 24); tileWidth = min(max(tileWidth, 110), 280)
    }

    mutating func use(_ new: Preset) { hold(new.energy) }
    /// Chosen by hand, so Auto ends.
    mutating func hold(_ new: Double) { (energy, songSetsEnergy) = (new, false) }
    /// Nothing moves. Auto never does that.
    var standsStill: Bool { !songSetsEnergy && energy < 0.005 }
    /// Nil between the named places.
    var preset: Preset? { Preset.allCases.first { abs($0.energy - energy) < 0.005 } }

    var strength: Double { energy }
    var speed: Double { energy < 0.005 ? 0 : 0.15 + 0.55 * energy }
    /// What moves the colors: what the energy brings along, and what was switched by hand.
    var drivers: LivingInput.Drivers { drivers(at: songSetsEnergy ? Preset.vivid.energy : energy) }
    func drivers(at energy: Double) -> LivingInput.Drivers {
        let fitting: LivingInput.Drivers = energy < 0.005 ? [] : energy < 0.45 ? [.tempo, .sections, .songType] : .all
        return fitting.subtracting(handSet).union(handOn.intersection(handSet))
    }
    mutating func set(_ driver: LivingInput.Drivers, _ isOn: Bool) {
        handSet.insert(driver)
        if isOn { handOn.insert(driver) } else { handOn.remove(driver) }
    }

    /// Everything in the Appearance panel, in a window and in full screen. Colors chosen for single albums and the folded part are not in it.
    mutating func takeLook(of other: Choices) {
        (energy, songSetsEnergy, handSet, handOn, pairing, tintedGround) = (other.energy, other.songSetsEnergy, other.handSet, other.handOn, other.pairing, other.tintedGround)
        (visualizer, highlights, glass) = (other.visualizer, other.highlights, other.glass)
        (pageOrder, layout, cards, edge, fullScreenEdge) = (other.pageOrder, other.layout, other.cards, other.edge, other.fullScreenEdge)
        (fullScreenGap, windowGap, gapWidth) = (other.fullScreenGap, other.windowGap, other.gapWidth)
    }
    /// For undo, which also brings back the colors of single albums.
    mutating func putBackLook(of old: Choices) {
        takeLook(of: old)
        albumPairings = old.albumPairings
    }
    /// What of the look is different, under a name for undo. Nil if none of it is.
    /// - Returns: `slides` for what a slider changes many times a second.
    func lookChange(from old: Choices) -> (name: String, slides: Bool)? {
        var names: [String] = [], slides = false
        func see<V: Equatable>(_ path: KeyPath<Choices, V>, _ name: (V) -> String) {
            if self[keyPath: path] != old[keyPath: path], !names.contains(name(self[keyPath: path])) { names.append(name(self[keyPath: path])) }
        }
        // A hand on the slider also ends Auto, which is one change and not two.
        if songSetsEnergy || energy == old.energy { see(\.songSetsEnergy) { $0 ? "Automatic Intensity" : "Intensity" } }
        see(\.energy) { _ in preset.map { $0.title + " Colors" } ?? "Intensity" }
        see(\.gapWidth) { _ in "Gap Width" }
        slides = !names.isEmpty
        see(\.pairing) { _ in "Colors for All Music" }
        see(\.albumPairings) { _ in "Color Pairing" }
        for path in [\Choices.handSet, \.handOn] { see(path) { _ in "What Moves the Colors" } }
        see(\.tintedGround) { _ in "Tinted Background" }
        see(\.highlights) { _ in "Brighter Highlights" }
        see(\.visualizer) { $0.map { $0.rawValue.capitalized + " Visualizer" } ?? "Visualizer Off" }
        see(\.glass) { $0.rawValue.capitalized + " Glass" }
        see(\.pageOrder) { _ in "Order of the Pages" }
        see(\.layout) { $0.title + " Layout" }
        see(\.cards) { _ in "Cards in Now Playing" }
        for path in [\Choices.edge, \.fullScreenEdge] { see(path) { $0.command.title } }
        for path in [\Choices.fullScreenGap, \.windowGap] { see(path) { _ in "Gaps" } }
        return names.isEmpty ? nil : names.count == 1 ? (names[0], slides) : ("Change of the Look", false)
    }
    var hasOwnLook: Bool {
        var copy = self
        copy.takeLook(of: Choices())
        return copy != self
    }
}

extension Edge {
    var command: AppCommand { switch self { case .bottom: .stripBottom; case .top: .stripTop; case .left: .stripLeft; case .right: .stripRight } }
}

/// Where somebody was, for the next start. Apart from the settings, because nobody chose it.
struct LastPlace: Codable, Equatable {
    var page = Page.library
    var path: [Place] = [.section(.albums)]
    var sort = TrackSort.title
    var isDescending = false
    var albumSort = AlbumSort.artist
    /// Nil in what an older version kept.
    var listSort: PlaylistsSort?
    /// The open tab beside the cover in Now Playing. Nil lets the song decide.
    var wordsTab: String?
    static let file = "place"
}

@MainActor @Observable final class Settings {
    var choices: Choices { didSet { if choices != oldValue { save(); onChange?(oldValue, choices) } } }
    @ObservationIgnored var onChange: ((_ old: Choices, _ new: Choices) -> Void)?
    @ObservationIgnored private let storage: Storage
    @ObservationIgnored private var saver: Task<Void, Never>?

    init(storage: Storage) {
        self.storage = storage
        choices = storage.load(Choices.self, "settings") ?? Choices()
    }

    /// A slider changes many times a second. Written once it rests.
    private func save() {
        saver?.cancel()
        saver = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            self?.saveNow()
        }
    }
    func saveNow() { try? storage.save(choices, "settings") }
}
