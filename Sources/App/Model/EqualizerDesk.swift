import AppKit
import Foundation
import Playback
import QuartzCore
import Shared
import SwiftUI

/// The equalizer's view model: what is chosen and held, the springs that the dots hang on, and one clock for
/// everything that moves. The sound follows `control` at once; only the picture swings.
@MainActor @Observable final class EqualizerDesk {
    enum Grip { case dot, low, high }
    struct Hold: Equatable { var band: Int; var grip: Grip }
    /// The output, after the eight bands.
    static let output = Equalizer.bandCount

    /// What is written in the output column. It changes ten times a second at most.
    struct Numbers: Equatable {
        var momentary: String?, shortTerm: String?, integrated: String?, truePeak: String?
        /// From where in the song the last two count.
        var since: String?
        var isOver = false, isOutOfPhase = false
        /// Bands, and 8 for the output.
        var clipping: Set<Int> = []
    }

    let control: EqualizerControl
    @ObservationIgnored let scope: EqualizerScope
    var isMono: Bool { didSet { if isMono != oldValue { saveStyle(); wake() } } }
    var selected = 0 { didSet { if selected != oldValue { wake() } } }
    /// What plays can't be equalized or measured.
    var isLocked = false { didSet { if isLocked != oldValue { letGo(); wake() } } }
    private(set) var numbers = Numbers()
    private(set) var held: Hold?
    /// The sheet for a preset's name, while it is open.
    enum Naming: Equatable { case new, rename(EqualizerControl.Preset) }
    var naming: Naming?
    /// Puts the fader in hand back where it was.
    @ObservationIgnored var giveBack: (() -> Void)?

    // For the drawing, which asks every frame.
    @ObservationIgnored var hovered: Hold? { didSet { if hovered != oldValue { wake() } } }
    /// The keyboard is on the plot.
    @ObservationIgnored var isKeyed = false { didSet { if isKeyed != oldValue { wake() } } }
    /// The system's Reduce Motion.
    @ObservationIgnored var isStill = false
    @ObservationIgnored private(set) var look: EqualizerLook
    @ObservationIgnored private var blend: Double
    @ObservationIgnored private(set) var time = 0.0
    @ObservationIgnored private var clips = [Double](repeating: -10, count: bandsAndSides)
    private static let bandsAndSides = Equalizer.bandCount + 1

    private struct Spring {
        var place: Double, speed = 0.0
        mutating func step(to end: Double, _ damping: Double, _ seconds: Double) {
            speed += ((end - place) * 260 - speed * damping) * seconds
            place += speed * seconds
        }
        func rests(at end: Double) -> Bool { abs(end - place) < 0.002 && abs(speed) < 0.02 }
    }
    @ObservationIgnored private var pitches: [Spring]
    @ObservationIgnored private var gains: [Spring]
    @ObservationIgnored private var level: Spring
    /// How far beyond its limit a dot is pulled.
    @ObservationIgnored private var overPull = 0.0
    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private weak var owner: NSView?
    @ObservationIgnored private var canvases: [Weak] = []
    @ObservationIgnored private var lastNumbers = 0.0
    /// Where the song is, in seconds. The app says it.
    @ObservationIgnored var songPlace: () -> Double = { 0 }
    /// Where in the song loudness and true peak began to count.
    @ObservationIgnored private var since = 0.0
    @ObservationIgnored private var settle: Task<Void, Never>?
    private struct Weak { weak var canvas: EqualizerCanvas? }
    private struct Style: Codable { var isMono = false }
    private static let file = "equalizer-style"

    init(storage: Storage?, clicks: Clicks = .shared) {
        self.storage = storage
        (gainFeel, pitchFeel, widthFeel) = (Feel(clicks), Feel(clicks), Feel(clicks))
        let control = EqualizerControl(storage: storage)
        self.control = control
        scope = EqualizerScope(control.core)
        let isMono = storage?.load(Style.self, Self.file)?.isMono ?? false
        (self.isMono, blend, look) = (isMono, isMono ? 1 : 0, isMono ? .mono : .color)
        let now = control.equalizer
        pitches = now.bands.map { Spring(place: log2($0.frequency)) }
        gains = now.bands.map { Spring(place: $0.gain) }
        level = Spring(place: now.level)
        showBands()
    }

    private func saveStyle() { try? storage?.save(Style(isMono: isMono), Self.file) }

    // MARK: What is drawn

    /// The bands where their springs have them, and the curve through them.
    @ObservationIgnored private(set) var bands: [Equalizer.Band] = []
    @ObservationIgnored private(set) var design = EqualizerDesign(Equalizer.flat.bands, rate: 48000)
    /// Another one for each curve, so that a picture knows when it has the newest.
    @ObservationIgnored private(set) var designNumber = 0
    var shownLevel: Double { level.place }
    private var rate: Double { control.core.rate > 0 ? control.core.rate : 48000 }

    private func showBands() {
        let new = zip(control.equalizer.bands.indices, control.equalizer.bands).map { $1.drawn(exp2(pitches[$0].place), gains[$0].place) }
        guard new != bands || design.widths.isEmpty else { return }
        bands = new
        designNumber += 1
        design = EqualizerDesign(new, rate: rate)
    }

    /// Where a band's dot sits: on the curve, or at its own gain while the band is off.
    func height(of band: Int) -> Double { bands[band].isOn ? design.curve(at: [bands[band].frequency])[0] : bands[band].gain }
    /// The band that the picture speaks of: the one in hand, under the pointer, or under the keyboard.
    var spokenOf: Int? { held?.band ?? hovered?.band ?? (isKeyed ? selected : nil) }
    /// How wide a band really is, which its neighbors limit.
    func width(of band: Int) -> Double { EqualizerDesign(control.equalizer.bands, rate: rate).widths[band] }
    func isClipping(_ place: Int) -> Bool { time - clips[place] < 2 }

    // MARK: Clicks

    /// What can be nudged: a dot, a band's width bars, or a fader, the output's too.
    enum Mark: Hashable { case dot(Int), width(Int), fader(Int) }
    private let gainFeel: Feel, pitchFeel: Feel, widthFeel: Feel
    /// When each was nudged. Nil until the next picture, which knows the time.
    @ObservationIgnored private var nudges: [Mark: Double?] = [:]
    /// 1 when it has just reached a stop or an end, and 0 when that has settled.
    func nudge(of mark: Mark) -> Double { nudges[mark].map { $0.map { Nudge.strength(time - $0) } ?? 1 } ?? 0 }

    private static let gainNotches = Notches(stops: [.init(place: 0, reach: 0.25)], ends: Equalizer.gains, endReach: 0.25)
    /// In octaves. 2 percent around the pitch the band begins with.
    private static func pitchNotches(_ band: Int) -> Notches {
        Notches(stops: [.init(place: log2(Equalizer.flat.bands[band].frequency), reach: log2(1.02))], ends: log2(Equalizer.frequencies.lowerBound)...log2(Equalizer.frequencies.upperBound), endReach: log2(1.02))
    }
    private static func widthNotches(_ band: Int) -> Notches {
        Notches(stops: [.init(place: log2(Equalizer.flat.bands[band].width), reach: log2(1.02))], ends: log2(Equalizer.widths.lowerBound)...log2(Equalizer.widths.upperBound), endReach: log2(1.02))
    }
    private func nudge(_ mark: Mark, if isReached: Bool) { if isReached { nudges[mark] = .some(nil) } }
    /// What a key, a scroll or a second click changed.
    private func feel(from old: Equalizer, asFader: Int? = nil) {
        let new = control.equalizer
        for band in new.bands.indices {
            let (a, b) = (old.bands[band], new.bands[band])
            if a.gain != b.gain { nudge(asFader == band ? .fader(band) : .dot(band), if: gainFeel.jump(Self.gainNotches, from: a.gain, to: b.gain, asFader == band ? "eq fader" : "eq dot gain")) }
            if a.frequency != b.frequency { nudge(.dot(band), if: pitchFeel.jump(Self.pitchNotches(band), from: log2(a.frequency), to: log2(b.frequency), "eq dot pitch")) }
            if a.width != b.width { nudge(.width(band), if: widthFeel.jump(Self.widthNotches(band), from: log2(a.width), to: log2(b.width), "eq width")) }
        }
        if old.level != new.level { nudge(.fader(Self.output), if: gainFeel.jump(Self.gainNotches, from: old.level, to: new.level, "eq output")) }
    }

    // MARK: The hand

    func take(_ hold: Hold) {
        guard !isLocked else { return }
        finishTurn()
        (selected, held, overPull) = (hold.band, hold, 0)
        let band = control.equalizer.bands[hold.band]
        gainFeel.begin(Self.gainNotches, at: band.gain)
        pitchFeel.begin(Self.pitchNotches(hold.band), at: log2(band.frequency))
        widthFeel.begin(Self.widthNotches(hold.band), at: log2(band.width))
        control.beginDrag()
        wake()
    }
    /// Moves the dot in hand. Beyond the limit it gives way only a little.
    func pull(to frequency: Double, gain: Double) {
        guard let held, held.grip == .dot else { return }
        let most = Equalizer.gains.upperBound, isCut = control.equalizer.bands[held.band].kind.isCut
        let inside = min(max(gain, -most), most)
        overPull = isCut ? 0 : (gain - inside) * 0.15
        control.edit { $0.move(held.band, to: frequency, gain: isCut ? $0.bands[held.band].gain : (inside * 10).rounded() / 10) }
        let band = control.equalizer.bands[held.band], gainStops = gainFeel.move(to: band.gain, "eq dot gain"), pitchStops = pitchFeel.move(to: log2(band.frequency), "eq dot pitch")
        nudge(.dot(held.band), if: gainStops || pitchStops)
        wake()
    }
    /// Moves a width bar in hand to this pitch.
    func widen(to frequency: Double) {
        guard let held, held.grip != .dot else { return }
        control.edit { equalizer in
            let center = equalizer.bands[held.band].frequency
            let way = held.grip == .low ? log2(center / frequency) : log2(frequency / center)
            equalizer.change(held.band) { $0.width = way }
        }
        nudge(.width(held.band), if: widthFeel.move(to: log2(control.equalizer.bands[held.band].width), "eq width"))
        wake()
    }
    func letGo(settles: Bool = true) {
        guard let held else { return }
        if held.grip == .dot, settles { control.edit { $0.move(held.band, to: $0.bands[held.band].frequency, gain: ($0.bands[held.band].gain * 2).rounded() / 2) } }
        (self.held, overPull) = (nil, 0)
        control.endDrag()
        wake()
    }

    /// Escape closes the sheet or gives up the drag before it leaves the page.
    func escape() -> Bool {
        if naming != nil { withAnimation(DS.Motion.calm()) { naming = nil }; return true }
        if let giveBack { self.giveBack = nil; giveBack(); return true }
        guard held != nil else { return false }
        (held, overPull) = (nil, 0)
        control.cancelDrag()
        wake()
        return true
    }

    /// Wheel, pinch and held keys: what follows closely counts as one step for undo.
    /// - Parameter fader: the fader that does it, if one does.
    func nudge(fader: Int? = nil, _ change: (inout Equalizer) -> Void) {
        guard !isLocked, held == nil else { return }
        let old = control.equalizer
        control.beginDrag()
        control.edit(change)
        feel(from: old, asFader: fader)
        settle?.cancel()
        settle = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            self?.finishTurn()
        }
        wake()
    }
    private func finishTurn() {
        guard let settle else { return }
        settle.cancel()
        self.settle = nil
        control.endDrag()
    }
    /// A change that is a step of its own.
    /// - Parameter feels: it is made on the plot itself, and not with a button or a typed number.
    func change(feels: Bool = false, _ change: (inout Equalizer) -> Void) {
        guard !isLocked else { return }
        finishTurn()
        let old = control.equalizer
        control.edit(change)
        if feels { feel(from: old) }
        wake()
    }
    func undo() { guard !isLocked else { return }; finishTurn(); control.undo(); wake() }
    func redo() { guard !isLocked else { return }; finishTurn(); control.redo(); wake() }

    func scaleWidth(_ band: Int, by factor: Double) {
        let now = width(of: band)
        nudge { $0.change(band) { $0.width = now * factor } }
    }
    func gain(_ place: Int) -> Double { place == Self.output ? control.equalizer.level : control.equalizer.bands[place].gain }
    func setGain(_ place: Int, _ gain: Double, in equalizer: inout Equalizer) {
        if place == Self.output { equalizer.level = gain } else { equalizer.move(place, to: equalizer.bands[place].frequency, gain: gain) }
    }

    // MARK: The clock

    /// A picture that wants to be drawn, for as long as it lives.
    func add(_ canvas: EqualizerCanvas) {
        canvases.removeAll { $0.canvas == nil || $0.canvas === canvas }
        canvases.append(Weak(canvas: canvas))
        wake()
    }

    /// The plot is there and can be seen. Nothing is measured or drawn without it.
    func show(in view: NSView) {
        if owner !== view { link?.invalidate(); link = nil }
        owner = view
        if link == nil {
            // Nothing was measured meanwhile, so what counts over a whole song begins here.
            scope.restart()
            since = songPlace()
            let link = view.displayLink(target: Ticker(self), selector: #selector(Ticker.tick))
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        scope.watch(true)
        time = 0
        wake()
    }
    /// It is covered or gone. Another that came in its place goes on.
    func hide(from view: NSView) {
        guard owner === view else { return }
        link?.invalidate()
        (link, owner) = (nil, nil)
        scope.watch(false)
        (naming, giveBack) = (nil, nil)
        letGo()
    }

    /// Another song. What can't be equalized is an Apple Music download.
    func songBegan(isLocked: Bool, album: String?, output: String?) {
        self.isLocked = isLocked
        control.nowPlaying(album: album, output: output)
        scope.restart()
        since = 0
        wake()
    }

    func wake() {
        guard let link, link.isPaused else { return }
        link.isPaused = false
    }

    @MainActor private final class Ticker: NSObject {
        weak var desk: EqualizerDesk?
        init(_ desk: EqualizerDesk) { self.desk = desk }
        @objc func tick(_ link: CADisplayLink) { desk?.tick(link) }
    }

    private func tick(_ link: CADisplayLink) {
        let isMoving = step(to: link.targetTimestamp)
        // As smooth as the screen can, for the waves as for the dots. In Low Power Mode only the hand gets that.
        let saves = ProcessInfo.processInfo.isLowPowerModeEnabled
        let rate: Float = held != nil || springsMove ? 120 : saves ? 30 : 120
        if link.preferredFrameRateRange.preferred != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 30), maximum: rate, preferred: rate) }
        let isWhole = EqualizerCanvas.draw(canvases.compactMap(\.canvas))
        // The last picture is the one that stays, so it has to arrive.
        if !isMoving, isWhole { link.isPaused = true }
    }
    @ObservationIgnored private var springsMove = false
    /// The drawing goes on while music plays. The first sound comes a moment after Play, and until then nothing would move.
    @ObservationIgnored var isPlaying = false { didSet { if isPlaying != oldValue { wake() } } }

    /// Everything up to this moment. Also for tests, which have no screen.
    /// - Returns: false when nothing moves any more.
    @discardableResult func step(to now: Double) -> Bool {
        let seconds = time == 0 ? 0 : min(max(now - time, 0), 0.05)
        time = now
        let equalizer = control.equalizer
        let hears = scope.update(equalizer, at: now)
        springsMove = swing(equalizer, seconds)
        showBands()
        let end = isMono ? 1.0 : 0.0
        if blend != end {
            blend = isMono ? min(1, blend + seconds / EQSize.swap) : max(0, blend - seconds / EQSize.swap)
            if isStill { blend = end }
            look = .between(blend)
        }
        for band in scope.bands.indices where scope.bands[band].level > -0.05 { clips[band] = now }
        if max(scope.left.level, scope.right.level) > -0.05 { clips[Self.output] = now }
        if now - lastNumbers > 0.1 || !hears { lastNumbers = now; write() }
        for (mark, start) in nudges {
            if start == nil { nudges[mark] = .some(now) } else if let start, now - start >= Nudge.seconds { nudges[mark] = nil }
        }
        return !nudges.isEmpty || !isLocked && (hears || isPlaying) || springsMove || blend != end || held != nil || !numbers.clipping.isEmpty
    }

    /// - Returns: whether any is still on its way.
    private func swing(_ equalizer: Equalizer, _ seconds: Double) -> Bool {
        let ends = equalizer.bands.enumerated().map { (log2($1.frequency), $1.gain + (held?.band == $0 ? overPull : 0)) }
        if isStill {
            for (band, end) in ends.enumerated() { (pitches[band], gains[band]) = (Spring(place: end.0), Spring(place: end.1)) }
            level = Spring(place: equalizer.level)
            return false
        }
        // Small steps, so that a late frame doesn't throw the dots around.
        let parts = max(1, Int((seconds * 240).rounded(.up))), part = seconds / Double(parts)
        var isMoving = false
        for (band, end) in ends.enumerated() {
            for _ in 0..<parts { pitches[band].step(to: end.0, 17, part); gains[band].step(to: end.1, 15, part) }
            if pitches[band].rests(at: end.0) { pitches[band] = Spring(place: end.0) } else { isMoving = true }
            if gains[band].rests(at: end.1) { gains[band] = Spring(place: end.1) } else { isMoving = true }
        }
        for _ in 0..<parts { level.step(to: equalizer.level, 15, part) }
        if level.rests(at: equalizer.level) { level = Spring(place: equalizer.level) } else { isMoving = true }
        return isMoving
    }

    private func write() {
        // Nothing is measured, so no number of the song before may stay.
        guard !isLocked else { if numbers != Numbers() { numbers = Numbers() }; return }
        func text(_ value: Double?) -> String? { value.flatMap { $0 > -100 ? Self.signed($0, plus: false) : nil } }
        let new = Numbers(momentary: text(scope.momentary), shortTerm: text(scope.shortTerm), integrated: text(scope.integrated), truePeak: text(scope.truePeak),
                          since: scope.integrated == nil ? nil : "since \(Int(since) / 60):" + String(format: "%02d", Int(since) % 60),
                          isOver: (scope.truePeak ?? -1) >= 0.05, isOutOfPhase: (scope.correlation ?? 0) < -0.005, clipping: Set(clips.indices.filter(isClipping)))
        if new != numbers { numbers = new }
    }

    // MARK: Words

    static func signed(_ value: Double, plus: Bool = true) -> String {
        let text = String(format: "%.1f", abs(value))
        return text == "0.0" ? text : (value < 0 ? "−" : plus ? "+" : "") + text
    }
    static func hertz(_ value: Double) -> String { value >= 1000 ? String(format: value >= 10_000 ? "%.1f kHz" : "%.2f kHz", value / 1000) : "\(Int(value.rounded())) Hz" }
}

extension Equalizer.Kind {
    var title: String {
        switch self { case .bell: "Bell"; case .lowShelf: "Low shelf"; case .highShelf: "High shelf"; case .lowCut: "Low cut"; case .highCut: "High cut" }
    }
}
