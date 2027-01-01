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
enum CardLayout: String, Codable, CaseIterable { case reading, stage, party }
enum GapStyle: String, Codable, CaseIterable { case black, scheme, desktop }
enum GlassStyle: String, Codable, CaseIterable { case clear, frosted, solid }
enum Preset: String, Codable, CaseIterable { case calm, standard, vivid, still }
enum VisualizerPlace: String, Codable, CaseIterable { case behind, stage }
enum AlbumView: String, Codable, CaseIterable { case grid, list }

/// Everything the person can choose. Kept as one file in the app's own storage.
struct Choices: Codable, Equatable {
    // Appearance
    var preset = Preset.standard
    /// Nil lets SingBing choose by the kind of cover.
    var pairing: Pairing?
    /// Chosen for one album, by its id.
    var albumPairings: [String: Pairing] = [:]
    var tintedGround = false
    var drivers = LivingInput.Drivers.all
    var strength = 0.55
    var speed = 0.45
    var visualizer: VisualizerStyle?
    var visualizerPlace = VisualizerPlace.behind
    var highlights = true
    var glass = GlassStyle.clear
    // Layout
    var pageOrder = Page.allCases
    var layout = CardLayout.reading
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
    /// Shortcuts the person changed. Nil means none.
    var keys: [AppCommand: KeyPress?] = [:]
    var startPage = Page.library
    // Playback
    var isLeveling = false
    // Library and lookups
    var services = Set(WebService.allCases)
    /// Folders, from the music folder on, that are left out.
    var skippedPaths: Set<String> = []

    init() {}

    /// A setting that an older version didn't have, or that can't be read, gets its default. The others stay.
    init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func take<V: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Choices, V>) {
            if let value = try? c.decode(V.self, forKey: key) { self[keyPath: path] = value }
        }
        take(.preset, \.preset); take(.pairing, \.pairing); take(.albumPairings, \.albumPairings); take(.tintedGround, \.tintedGround)
        take(.drivers, \.drivers); take(.strength, \.strength); take(.speed, \.speed); take(.visualizer, \.visualizer)
        take(.visualizerPlace, \.visualizerPlace); take(.highlights, \.highlights); take(.glass, \.glass)
        take(.pageOrder, \.pageOrder); take(.layout, \.layout); take(.edge, \.edge); take(.fullScreenEdge, \.fullScreenEdge)
        take(.fullScreenGap, \.fullScreenGap); take(.windowGap, \.windowGap); take(.gapWidth, \.gapWidth); take(.queueShown, \.queueShown)
        take(.albumView, \.albumView); take(.tileWidth, \.tileWidth); take(.isLeveling, \.isLeveling); take(.services, \.services); take(.skippedPaths, \.skippedPaths)
        take(.volumeTravel, \.volumeTravel); take(.largeRows, \.largeRows); take(.keys, \.keys); take(.startPage, \.startPage); take(.origin, \.origin)
        volumeTravel = min(max(volumeTravel, 0.5), 2)
        if Set(pageOrder) != Set(Page.allCases) || pageOrder.count != Page.allCases.count { pageOrder = Page.allCases }
        strength = min(max(strength, 0), 1); speed = min(max(speed, 0), 1)
        gapWidth = min(max(gapWidth, 8), 24); tileWidth = min(max(tileWidth, 110), 280)
    }

    mutating func use(_ new: Preset) {
        preset = new
        switch new {
        case .calm: (drivers, strength, speed) = ([.tempo, .sections, .songType], 0.35, 0.3)
        case .standard: (drivers, strength, speed) = (.all, 0.55, 0.45)
        case .vivid:
            (drivers, strength, speed, highlights) = (.all, 0.9, 0.65, true)
            if visualizer == nil { visualizer = .halftone }
        case .still: (drivers, strength, speed) = ([], 0.55, 0)
        }
    }
}

@MainActor @Observable final class Settings {
    var choices: Choices { didSet { if choices != oldValue { save() } } }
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
