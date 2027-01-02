import Foundation
import Observation
import Shared

/// The equalizer as the view sees it: the settings, A and B, undo, presets, and what it is kept for.
///
/// Every change reaches the sound at once. What it does to a song is in `EqualizerCore`.
@MainActor @Observable public final class EqualizerControl {
    public struct Preset: Codable, Sendable, Equatable, Identifiable {
        public var name: String
        let bands: [Equalizer.Band]
        public var id: String { name }
        init(_ name: String, _ bands: [Equalizer.Band]) { (self.name, self.bands) = (name, bands) }
    }
    public enum Side: Int, Codable, Sendable, CaseIterable { case a, b }
    /// What a setting is kept for.
    public enum Reach: String, Sendable, CaseIterable { case everything, album, output }

    private struct Pair: Codable, Equatable {
        var a = Equalizer.flat, b = Equalizer.flat, side = Side.a
        var current: Equalizer {
            get { side == .a ? a : b }
            set { if side == .a { a = newValue } else { b = newValue } }
        }
    }
    private struct Saved: Codable {
        var everything = Pair()
        var albums: [String: Pair] = [:], outputs: [String: Pair] = [:]
        var presets: [Preset] = []
    }

    public static let builtIn: [Preset] = [
        ("Flat", [0, 0, 0, 0, 0, 0, 0, 0]), ("Warm", [3, 4, 2.5, 1, 0, -1.5, -2.5, -3.5]), ("Bright", [-1, -0.5, 0, 0, 1, 2.5, 4, 4.5]),
        ("Bass", [6, 5, 2.5, 0, 0, 0, 0, 0]), ("Voice", [-3, -2, 0, 2.5, 4, 3, 0, -1]), ("Night", [3.5, 2, 0, -1, 0, 1.5, 0, -3]),
    ].map { Preset($0, Equalizer(gains: $1).bands) }

    /// For the audio player and the meters.
    @ObservationIgnored public let core: EqualizerCore
    private var saved: Saved { didSet { summarize() } }
    public private(set) var reach = Reach.everything { didSet { summarize() } }

    /// What the buttons show. While a dot is pulled, `equalizer` changes with every step of the hand and this doesn't,
    /// so a view that needs no more than this isn't made anew each time.
    public struct Summary: Equatable, Sendable {
        /// The preset that the curve is, if it is one.
        public var preset: String?
        public var presets: [Preset] = []
        public var own: Set<String> = []
        public var side = Side.a
        public var part = Equalizer.Part.stereo
        public var isOn = true
        /// It changes the sound.
        public var isHeard = false
    }
    public private(set) var summary = Summary()
    private func summarize() {
        let now = equalizer
        let isHeard = now.isOn && (now.level != 0 || !now.muted.isEmpty || !now.solo.isEmpty || Equalizer.Part.allCases.contains { now.bands(of: $0).contains { $0.isOn && ($0.gain != 0 || $0.kind.isCut) } })
        let new = Summary(preset: preset?.name, presets: presets, own: Set(saved.presets.map(\.name)), side: side, part: now.part, isOn: now.isOn, isHeard: isHeard)
        if new != summary { summary = new }
    }
    private var album: String?
    private var output: String?

    /// How it was before a change, or a preset that was deleted.
    private enum Step { case pair(Pair), deleted(Preset, at: Int) }
    private var undos: [Step] = []
    private var redos: [Step] = []
    /// From the first touch of a drag to its end, which is one step back.
    @ObservationIgnored private var held: Pair?
    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private var saver: Task<Void, Never>?
    nonisolated static let file = "playback/equalizer", mostSteps = 60

    public init(storage: Storage?) {
        self.storage = storage
        let saved = storage?.load(Saved.self, Self.file) ?? Saved()
        self.saved = saved
        core = EqualizerCore(saved.everything.current)
        summarize()
    }
    isolated deinit { saver?.cancel() }

    // MARK: The settings

    public var equalizer: Equalizer { pair.current }
    public var side: Side { pair.side }

    private var pair: Pair {
        get {
            switch reach {
            case .everything: saved.everything
            case .album: album.flatMap { saved.albums[$0] } ?? saved.everything
            case .output: output.flatMap { saved.outputs[$0] } ?? saved.everything
            }
        }
        set {
            switch reach {
            case .everything: saved.everything = newValue
            case .album: if let album { saved.albums[album] = newValue }
            case .output: if let output { saved.outputs[output] = newValue }
            }
            core.set(newValue.current)
            save()
        }
    }

    /// One step that can be undone. During a drag the whole drag is the step.
    public func edit(_ change: (inout Equalizer) -> Void) {
        var new = pair
        change(&new.current)
        put(new)
    }

    private func put(_ new: Pair) {
        guard new != pair else { return }
        if held == nil { remember(pair) }
        pair = new
    }

    public func beginDrag() { if held == nil { held = pair } }
    /// Everything is as it was when the drag began.
    public func cancelDrag() {
        guard let old = held else { return }
        held = nil
        if old != pair { pair = old }
    }
    public func endDrag() {
        guard let old = held else { return }
        held = nil
        if old != pair { remember(old) }
    }

    private func remember(_ old: Pair) {
        remember(.pair(old))
    }
    private func remember(_ step: Step) {
        undos.append(step)
        if undos.count > Self.mostSteps { undos.removeFirst() }
        redos = []
    }

    public var canUndo: Bool { !undos.isEmpty }
    public var canRedo: Bool { !redos.isEmpty }
    public func undo() {
        endDrag()
        switch undos.popLast() {
        case .pair(let old): redos.append(.pair(pair)); pair = old
        case .deleted(let preset, let place):
            redos.append(.deleted(preset, at: place))
            // Another may have taken its name since.
            if isFree(preset.name) { saved.presets.insert(preset, at: min(place, saved.presets.count)); save() }
        case nil: break
        }
    }
    public func redo() {
        endDrag()
        switch redos.popLast() {
        case .pair(let new): undos.append(.pair(pair)); pair = new
        case .deleted(let preset, let place): undos.append(.deleted(preset, at: place)); saved.presets.removeAll { $0 == preset }; save()
        case nil: break
        }
    }

    /// Bands, output gain, mute and solo as they were at first. What is being worked on, and on or off, stay.
    public func reset() {
        edit {
            let (part, isOn) = ($0.part, $0.isOn)
            $0 = .flat
            ($0.part, $0.isOn) = (part, isOn)
        }
    }

    // MARK: A and B

    public func choose(_ side: Side) {
        var new = pair
        new.side = side
        put(new)
    }
    public func copyToOther() {
        var new = pair
        if new.side == .a { new.b = new.a } else { new.a = new.b }
        put(new)
    }

    // MARK: Presets

    public var presets: [Preset] { Self.builtIn + saved.presets }
    /// The one that the curve is, if it is one.
    public var preset: Preset? { presets.first { $0.bands == equalizer.bands } }
    public func isOwn(_ preset: Preset) -> Bool { saved.presets.contains { $0.name == preset.name } }
    public func use(_ preset: Preset) { edit { $0.take(preset.bands) } }

    /// Whether a new preset may have this name: not empty, and no other has it.
    public func isFree(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !presets.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
    @discardableResult public func keep(as name: String) -> Bool {
        guard isFree(name) else { return false }
        saved.presets.append(Preset(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)), equalizer.bands))
        save()
        return true
    }
    @discardableResult public func rename(_ preset: Preset, to name: String) -> Bool {
        guard isFree(name), let place = saved.presets.firstIndex(where: { $0.name == preset.name }) else { return false }
        saved.presets[place].name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        save()
        return true
    }
    public func delete(_ preset: Preset) {
        guard let place = saved.presets.firstIndex(where: { $0.name == preset.name }) else { return }
        endDrag()
        remember(.deleted(saved.presets.remove(at: place), at: place))
        save()
    }

    // MARK: What it is kept for

    /// Another song or another output. An album's own setting comes before that of the output.
    public func nowPlaying(album: String?, output: String?) {
        guard album != self.album || output != self.output else { return }
        let old = pair
        endDrag()
        (self.album, self.output) = (album, output)
        settle(from: old)
    }

    public func isPossible(_ reach: Reach) -> Bool {
        switch reach {
        case .everything: true
        case .album: album != nil
        case .output: output != nil
        }
    }

    /// Keeps the present setting for this album or this output from now on, or goes back to the one for all music.
    public func keep(for reach: Reach) {
        guard reach != self.reach, isPossible(reach) else { return }
        let old = pair
        if let album { saved.albums[album] = reach == .album ? old : nil }
        if reach != .album, let output { saved.outputs[output] = reach == .output ? old : nil }
        settle(from: old)
        save()
    }

    private func settle(from old: Pair) {
        let new: Reach = album.flatMap { saved.albums[$0] } != nil ? .album : output.flatMap { saved.outputs[$0] } != nil ? .output : .everything
        if new != reach { reach = new } else { summarize() }
        guard pair != old else { return }
        (undos, redos) = ([], [])
        core.set(equalizer)
    }

    // MARK: Keeping

    /// At once, for when the app quits.
    public func saveNow() {
        saver?.cancel()
        saver = nil
        try? storage?.save(saved, Self.file)
    }

    private func save() {
        guard let storage, saver == nil else { return }
        saver = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1), tolerance: .seconds(1)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.saver = nil
            let saved = self.saved
            await Task.detached(priority: .utility) { try? storage.save(saved, Self.file) }.value
        }
    }
}
