import AppKit
import Observation
import Playback
import QuartzCore
import Shared
import SongParts

/// The voice bar of karaoke: what an amount means for the sound, and where the bar settles.
enum VoiceAmount {
    enum Stop: Double, CaseIterable { case gone = 0, guide = 0.55, full = 1
        var name: String { switch self { case .gone: "Gone"; case .guide: "Guide"; case .full: "Full" } } }
    /// How near to a stop it settles on it.
    static let near = 0.025
    @MainActor static let notches = Notches(stops: [.init(place: Stop.guide.rawValue, reach: near)], ends: 0...1, endReach: near)

    static func settled(_ raw: Double) -> Double {
        let raw = min(1, max(0, raw))
        return Stop.allCases.first { abs($0.rawValue - raw) <= near }?.rawValue ?? raw
    }
    /// As the ear takes it. Guide is 10 dB less, set by ear. From there up it is the amount squared. Below it falls more slowly
    /// than the square would, because the music covers a voice that is 24 dB down.
    static func level(_ amount: Double) -> Float {
        let a = min(1, max(0, amount)), guide = Stop.guide.rawValue
        if a >= guide { return Float(a * a) }
        let low = 0.1, down = 20 * log10(guide * guide)
        if a >= low { return Float(pow(10, (down + (-20 - down) * (guide - a) / (guide - low)) / 20)) }
        return Float(a)
    }
    /// The amount that gives a level.
    static func amount(_ level: Float) -> Double {
        var (a, b) = (0.0, 1.0)
        for _ in 0..<24 { let m = (a + b) / 2; if self.level(m) < level { a = m } else { b = m } }
        return settled(b)
    }
    static func text(_ amount: Double) -> String { amount <= 0 ? "Gone" : "\(Int((amount * 100).rounded()))%" }
}

/// Runs Karaoke and Inside the Song, which share one black stage: the four bodies, the fingers on them, the voice's amount,
/// and what all of that means for the sound.
@MainActor @Observable final class SongStage {
    let shop: PartsShop
    @ObservationIgnored let bodies = Bodies()
    @ObservationIgnored private(set) var motion = BodyMotion()
    @ObservationIgnored var scene = StagePainter.Scene()
    /// The stage inside the view that draws: below the head and above the lines at the bottom. From its top left corner.
    @ObservationIgnored var room = CGRect.zero

    /// Which of the two is open. Nil for anything else.
    private(set) var view: SongView?
    /// How much of the singer is left, 0 to 1. Kept while karaoke is open, across songs.
    private(set) var amount = 1.0
    /// Counts the stops that were reached, each of which is shown.
    private(set) var nudges = 0
    /// The bodies are out, and can be taken.
    private(set) var isApart = false
    private(set) var labels: [Label] = []
    /// At least one was flicked off the stage.
    private(set) var someAreAway = false
    /// What is said about a held body has a ground of this size. A name has none.
    struct Label: Identifiable, Equatable { var id: Int, text: String, at: CGPoint, light: Double, ground: CGSize? }
    /// Where the reading of each body stands beside it. It glides when the nearest other body changes.
    @ObservationIgnored private var beside = [StagePoint?](repeating: nil, count: 4)
    private static let letter = NSAttributedString(string: "0", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold), .kern: 0.6]).size()

    /// What was shown before, so that it isn't shown forever.
    private struct Seen: Codable, Equatable {
        /// Inside the Song was opened this often.
        var visits = 0
        /// Dragged, flicked, brought back: how many of the three are known.
        var steps = 0
    }
    private var seen: Seen { didSet { if seen != oldValue { try? storage?.save(seen, Self.file) } } }
    private static let file = "inside-the-song"
    var wasInside: Bool { seen.visits > 0 }
    /// One thing at a time, each until it was done once.
    var hint: String? {
        guard view == .inside, isApart else { return nil }
        if seen.steps == 2, !someAreAway { return "Tap the black to put the song together." }
        return ["Drag any of them. Nearer to you is louder.", "Flick one off the stage to remove it. Hold one still to hear it alone.",
                "Tap its spark to bring it back. Tap the black to put the song together."].dropFirst(seen.steps).first
    }

    // What the app says
    @ObservationIgnored var clock: () -> SongClock = { SongClock() }
    @ObservationIgnored var isPlaying = false { didSet { if isPlaying != oldValue { wake() } } }
    /// Changes the open view.
    @ObservationIgnored var open: (SongView?) -> Void = { _ in }
    /// The view that draws, to be told that something moves again.
    @ObservationIgnored var wake: () -> Void = {}
    @ObservationIgnored var isStill = false { didSet { bodies.reduceMotion = isStill } }
    var colors = PartColors.resting { didSet { if colors != oldValue { scene.colors = colors.all; wake() } } }
    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private let clicks: Clicks
    @ObservationIgnored private let voiceFeel: Feel
    @ObservationIgnored private var beforeGone = 1.0
    /// Seconds of drawn time, and when the song came apart and a step was learned.
    @ObservationIgnored private var time = 0.0
    @ObservationIgnored private var cameIn = -100.0
    @ObservationIgnored private var stepDoneAt = 0.0
    @ObservationIgnored private var showsOnce = false
    @ObservationIgnored private var hold: (id: Int, at: StagePoint, began: Double)?
    /// Where each finger is on the whole page, and the room as it is drawn while the queue comes or goes.
    @ObservationIgnored private var fingers: [Int: StagePoint] = [:]
    @ObservationIgnored private(set) var drawnRoom = CGRect.zero
    @ObservationIgnored private var glidesUntil = -1.0
    @ObservationIgnored private var nearness = [Double?](repeating: nil, count: 4)
    @ObservationIgnored private var address: URL?
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var wishes: [PartsCore.Wish] = []
    /// The singer's level in karaoke, which holds until its body stands where that is heard.
    @ObservationIgnored private var voiceCarried: Float?
    /// Another song plays, and nobody has moved anything in it yet.
    @ObservationIgnored private var startsWhole = false
    /// When the black came up. The closed knot is seen for a moment before it opens.
    @ObservationIgnored private var shownAt = -1.0

    init(shop: PartsShop, storage: Storage?, clicks: Clicks = .shared) {
        (self.shop, self.storage, self.clicks, voiceFeel) = (shop, storage, clicks, Feel(clicks))
        seen = storage?.load(Seen.self, Self.file) ?? Seen()
    }

    // MARK: Coming and going

    /// Another view was opened, or none.
    func show(_ new: SongView?) {
        let new = new == .karaoke || new == .inside ? new : nil, old = view
        guard new != old else { return }
        closing?.cancel(); closing = nil
        hold = nil
        bodies.hovered = nil
        if old == .inside {
            voiceCarried = nil
            // The singer takes its level along to the bar.
            if new == .karaoke { amount = isApart ? VoiceAmount.amount(min(1, bodies.sound(0).level)) : 1 }
            bodies.goTogether()
            isApart = false
        }
        if old == .karaoke {
            voiceCarried = new == .inside && amount < 1 ? VoiceAmount.level(amount) : nil
            amount = 1
        }
        view = new
        if old == nil { shownAt = time }
        if new == nil { fadeBack() } else { send(now: true) }
        wake()
    }

    /// The song becomes whole again within 300 ms, whether anything is drawn meanwhile or not.
    private func fadeBack() {
        let from = wishes
        closing = Task { [weak self] in
            for step in 1...20 {
                guard (try? await Task.sleep(for: .milliseconds(15))) != nil, let self else { return }
                let part = Float(step) / 20
                self.set(from.map { .init(level: $0.level + (1 - $0.level) * part, angle: $0.angle, placing: $0.placing * (1 - part)) }, for: self.soundsFor)
            }
            self?.set([.init(), .init(), .init(), .init()], for: nil)
        }
    }
    @ObservationIgnored private var soundsFor: URL?
    private func set(_ new: [PartsCore.Wish], for song: URL?) {
        guard new != wishes || song != soundsFor else { return }
        (wishes, soundsFor) = (new, song)
        shop.core.set(new, for: song)
    }

    private func comeApart() {
        bodies.goInside()
        isApart = true
        startsWhole = false
        if let level = voiceCarried { if level <= 0 { bodies.sendAway(0) } else { bodies.nearer(0, 20 * log10(Double(level))) } }
        (cameIn, stepDoneAt) = (time, time)
        showsOnce = seen.visits < 3
        seen.visits += 1
    }
    private func know(_ step: Int) { if seen.steps == step { seen.steps = step + 1; stepDoneAt = time } }

    // MARK: The singer

    /// - Parameter isByHand: false for what changes by itself.
    func setAmount(_ raw: Double) {
        let new = VoiceAmount.settled(raw)
        if new <= 0, amount > 0 { beforeGone = amount }
        if voiceFeel.move(to: min(1, max(0, raw)), "voice") { nudges += 1 }
        if new != amount { amount = new; wake() }
    }
    /// A hand takes the bar.
    func takeVoice() { voiceFeel.begin(VoiceAmount.notches, at: amount) }
    /// One change that is no drag: a key, or a word under the bar.
    func jumpAmount(to new: Double) { takeVoice(); setAmount(new) }
    func stepAmount(_ by: Double) {
        // A small step has to lead out of the place that it settles on.
        let goal = amount + by
        jumpAmount(to: VoiceAmount.settled(goal) == amount ? amount + (by < 0 ? -1 : 1) * (VoiceAmount.near + 0.001) : goal)
    }
    func goneOrBack() { jumpAmount(to: amount > 0 ? 0 : beforeGone) }
    /// Nothing of the singer can be changed yet, or at all.
    var isLocked: Bool { !shop.isAwake || shop.state.isImpossible }

    // MARK: Fingers

    private func note(_ id: Int, _ p: StagePoint) { fingers[id] = p + StagePoint(drawnRoom.midX, drawnRoom.midY) }
    func down(_ id: Int, _ p: StagePoint, _ now: Double) {
        note(id, p)
        if view == .inside {
            bodies.down(id, p, now)
            if bodies.heldCount > 0 { bodies.picked = nil; scene.keyboard = false }
            else if !isApart { tapped = true }
        } else if view == .karaoke, hold == nil { hold = (id, p, time) }
    }
    /// The black was touched while the song is still whole.
    @ObservationIgnored private var tapped = false
    func move(_ id: Int, _ p: StagePoint, _ now: Double) {
        note(id, p)
        if let h = hold, h.id == id, (p - h.at).size > 14 { hold = nil }
        // The finger that opened the song may go on and take the body it reaches.
        if view == .inside { bodies.move(id, p, now) }
    }
    func up(_ id: Int, _ p: StagePoint, _ now: Double) {
        fingers[id] = nil
        if hold?.id == id { hold = nil }
        if view == .inside, bodies.up(id, p, now) || tapped { open(nil) }
        tapped = false
    }
    /// Let go without a flick or a tap.
    func forget(_ id: Int) { fingers[id] = nil; if hold?.id == id { hold = nil }; bodies.forget(id); tapped = false }
    /// Twice on the singer leads to karaoke.
    func doubleTap(_ p: StagePoint) -> Bool {
        guard view == .inside, isApart, bodies.hit(p) == 0 else { return false }
        open(.karaoke)
        return true
    }

    enum Under { case nothing, body, held, spark }
    /// What the pointer is over, which is also shown.
    @discardableResult func hover(_ p: StagePoint?) -> Under {
        let over = view == .inside && isApart ? p.flatMap(bodies.hit) : nil
        if over != bodies.hovered { bodies.hovered = over; wake() }
        if bodies.heldCount > 0 { return .held }
        if over != nil { return .body }
        return view == .inside && p.flatMap(bodies.hitSpark) != nil ? .spark : .nothing
    }
    /// On the way from one view to the other.
    var isTurning: Bool { hold != nil || scene.karaoke > 0 && scene.karaoke < 1 || time - shownAt < 0.5 || time < glidesUntil }

    // MARK: Keys

    /// - Returns: whether the key meant something here.
    func takes(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift]), isShift = flags == .shift
        guard flags.isEmpty || isShift else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        defer { wake() }
        if view == .karaoke {
            guard !isLocked else { return false }
            let step = isShift ? 0.01 : 0.05
            switch key {
            case "-", "_": stepAmount(-step)
            case "=", "+": stepAmount(step)
            case "0" where !event.isARepeat: goneOrBack()
            default: return false
            }
            return true
        }
        guard view == .inside, isApart else { return false }
        func pick(_ i: Int?) { bodies.picked = i; scene.keyboard = i != nil; bodies.hearAlone(nil) }
        switch event.keyCode {
        case 48:
            // Through the four, and then on to what else there is in the window.
            let next = isShift ? (bodies.picked ?? 4) - 1 : (bodies.picked ?? -1) + 1
            pick((0...3).contains(next) ? next : nil)
            return bodies.picked != nil
        case 123...126:
            guard let i = bodies.picked else { return false }
            let n = isShift ? 96.0 : 24
            bodies.nudge(i, event.keyCode == 123 ? [-n, 0] : event.keyCode == 124 ? [n, 0] : event.keyCode == 125 ? [0, n] : [0, -n])
            return true
        default: break
        }
        switch key {
        case "1", "2", "3", "4": pick(Int(key)! - 1)
        case "r": bodies.everyoneHome()
        case "m": if let i = bodies.picked { if !event.isARepeat { toggleAway(i) } } else { return false }
        case "s": if let i = bodies.picked { if !event.isARepeat { bodies.hearAlone(i) } } else { return false }
        case "-", "_": if let i = bodies.picked { bodies.nearer(i, -1.5) } else { return false }
        case "=", "+": if let i = bodies.picked { bodies.nearer(i, 1.5) } else { return false }
        default: return false
        }
        return true
    }
    func letGo(_ event: NSEvent) { if view == .inside, event.charactersIgnoringModifiers?.lowercased() == "s" { bodies.hearAlone(nil); wake() } }
    /// The key may be let go in another app, which doesn't tell.
    func letGoOfKeys() { bodies.hearAlone(nil); wake() }
    func toggleAway(_ i: Int) { bodies.isAway(i) ? bodies.bringBack(i) : bodies.sendAway(i); wake() }
    /// For VoiceOver.
    func step(_ i: Int, louder: Bool) { if bodies.isAway(i) { if louder { bodies.bringBack(i) } } else { bodies.nearer(i, louder ? 1.5 : -1.5) }; wake() }

    // MARK: Time

    /// Inside, the reason stands where the song would be, so nothing shines behind the words.
    private var light: Double { !shop.state.isImpossible ? 1 : view == .inside ? 0 : 0.62 }
    /// Whether anything of the picture moves.
    var needsFrames: Bool {
        // In karaoke the stage is black, and the page above it draws for itself.
        isPlaying && view != .karaoke || scene.light != light || bodies.isMoving || hold != nil || time < glidesUntil || (view == .inside && (isApart != bodies.isInside || (!isApart && shop.isAwake) || time - cameIn < 8 || (isApart && seen.steps == 2)))
            || scene.karaoke != (view == .karaoke ? 1 : 0) || view != .karaoke && (motion.open > 0.01 || motion.kick > 0.01) || time - shownAt < 0.5
    }

    /// One frame of the picture, and with it everything that the sound has to know.
    /// - Parameter moment: when it will be seen, which counts like `CACurrentMediaTime()`.
    func step(_ dt: Double, size: CGSize, at moment: Double) {
        time += dt
        let room = glide(room.width > 100 && room.height > 100 ? room : CGRect(origin: .zero, size: size), dt)
        // While the page is still being laid out, its size says nothing.
        let isLaidOut = room.width > 100 && room.height > 100
        if isLaidOut { bodies.half = StagePoint(room.width / 2, room.height / 2) }
        scene.size = size
        scene.shift = StagePoint(room.midX - size.width / 2, room.midY - size.height / 2)
        if address != shop.address {
            address = shop.address
            // Another song starts whole, and comes apart by itself as soon as it can.
            if isApart { bodies.goTogether(); isApart = false }
            (startsWhole, voiceCarried) = (true, nil)
        }
        if isLaidOut, view == .inside, !isApart, shop.isAwake, bodies.apart < 0.05, isStill || time - shownAt > 0.18 { comeApart() }
        if let h = hold {
            let full = min(1, (time - h.began) / 0.35)
            scene.hold = (h.at, full)
            if full >= 1 { hold = nil; open(.inside) }
        } else { scene.hold = nil }
        bodies.step(dt, moment)
        if isApart {
            if showsOnce, time - cameIn > 1.1 { showsOnce = false; if bodies.isUntouched { bodies.showOnce() } }
            if bodies.heldCount == 0, !bodies.isUntouched { know(0) }
            if seen.steps == 1, bodies.bodies.indices.contains(where: bodies.isAway) { know(1) }
            if seen.steps == 2, time - stepDoneAt > 12 { know(2) }
        }
        let away = isApart && bodies.bodies.indices.contains(where: bodies.isAway)
        if away != someAreAway { someAreAway = away }
        feelTheRing()

        let heard = clock().seconds(at: moment)
        motion.advance(shop.song, heard: heard, dt: dt, playing: isPlaying)
        fade(dt)
        send(now: false)
        write(room, dt)
    }

    /// The queue opens or closes beside the stage, and the stage moves over as the page around it does.
    func makeRoom() { if !isStill { glidesUntil = time + 0.6 }; wake() }
    private func glide(_ goal: CGRect, _ dt: Double) -> CGRect {
        let old = drawnRoom
        guard goal != old else { return goal }
        if time < glidesUntil, old.width > 100 {
            let part = 1 - exp(-dt * 13)
            func near(_ a: Double, _ b: Double) -> Double { abs(b - a) < 0.3 ? b : a + (b - a) * part }
            drawnRoom = CGRect(x: near(old.minX, goal.minX), y: near(old.minY, goal.minY), width: near(old.width, goal.width), height: near(old.height, goal.height))
        } else { drawnRoom = goal }
        // What is held stays under its finger, wherever the middle of the stage goes.
        if old.width > 100, old.midX != drawnRoom.midX || old.midY != drawnRoom.midY {
            bodies.half = StagePoint(drawnRoom.width / 2, drawnRoom.height / 2)
            for (id, p) in fingers { bodies.carry(id, p - StagePoint(drawnRoom.midX, drawnRoom.midY)) }
        }
        return drawnRoom
    }

    /// A click where a body that is held crosses the place where it sounds as in the song.
    private func feelTheRing() {
        for i in bodies.bodies.indices {
            guard isApart, case .held = bodies.bodies[i].place else { nearness[i] = nil; continue }
            let dB = bodies.decibels(i)
            if let was = nearness[i], was * dB < 0 || (dB == 0 && was != 0) { clicks.click(.stop, "inside", isByHand: true); nearness[i] = dB }
            else if nearness[i] == nil || abs(dB) > 0.5 { nearness[i] = dB }
        }
    }

    /// The bar of karaoke with its words above and below it.
    static let barHeight = DS.Size.voiceBar + 2 * DS.Size.touch + 2 * DS.Space.s
    /// The four go out for karaoke and come back.
    private func fade(_ dt: Double) {
        let goal = view == .karaoke ? 1.0 : 0
        scene.karaoke += (goal - scene.karaoke) * (isStill ? 1 : 1 - exp(-dt * 8))
        if abs(goal - scene.karaoke) < 0.002 { scene.karaoke = goal }
        scene.light += (light - scene.light) * (isStill ? 1 : 1 - exp(-dt * 8))
        if abs(light - scene.light) < 0.005 { scene.light = light }
    }

    /// Tells the sound where everything is.
    private func send(now: Bool) {
        guard view != nil else { return }
        var new = [PartsCore.Wish](repeating: .init(), count: PartsCore.partCount)
        for (i, body) in bodies.bodies.enumerated() where isApart || bodies.apart > 0.001 && !startsWhole {
            let sound = bodies.sound(i)
            new[body.part.rawValue] = .init(level: sound.level, angle: sound.angle, placing: sound.placing)
        }
        if let level = voiceCarried {
            if isApart, bodies.bodies[0].place != .springing { voiceCarried = nil } else { new[SongPart.voice.rawValue].level = level }
        }
        if view == .karaoke { new[SongPart.voice.rawValue] = .init(level: VoiceAmount.level(amount)) }
        // Karaoke goes on with the next song. Inside, the next song starts whole, without a gap between the two.
        set(new, for: view == .karaoke ? nil : address ?? shop.address)
    }

    private func write(_ room: CGRect, _ dt: Double) {
        var made: [Label] = []
        if isApart {
            let names = min(1, max(0, (time - cameIn) / 0.2)) * min(1, max(0, (7.4 - (time - cameIn)) / 0.4))
            func rounded(_ x: Double) -> Double { (x * 50).rounded() / 50 }
            func add(_ id: Int, _ text: String, _ at: StagePoint, _ light: Double, ground: CGSize? = nil) { made.append(Label(id: id, text: text, at: CGPoint(x: room.width / 2 + at.x, y: room.height / 2 + at.y), light: rounded(light), ground: ground)) }
            // The names give way to what is said about the one that is held.
            let rest = 1 - (bodies.bodies.map(\.label).max() ?? 0)
            for (i, b) in bodies.bodies.enumerated() {
                let far = extent(i) + 16
                if b.label > 0.02 {
                    let text = describe(i), ground = CGSize(width: (Double(text.count) * Self.letter.width).rounded(.up) + 12, height: Self.letter.height.rounded(.up) + 12)
                    let want = reading(i, ground), was = beside[i] ?? want, left = want - was
                    let now = isStill || left.size < 0.5 ? want : was + left * (1 - exp(-dt / 0.05))
                    beside[i] = now
                    add(i, text, b.at + now, 0.82 * b.label, ground: ground)
                } else { beside[i] = nil }
                // While the song opens all four come from the middle, where their names would lie on top of each other.
                let name = max(names * min(1, b.at.size / 100), b.hover) * rest
                // Below it, or above it where the stage ends.
                if name > 0.02, !bodies.isAway(i) { add(10 + i, b.part.name.uppercased(), b.at + StagePoint(0, b.at.y + far < bodies.half.y + 18 ? far : -far), 0.62 * name) }
            }
            if names > 0.02 { add(20, "YOU", StagePoint(0, 20), 0.62 * names * rest) }
        }
        if made != labels { labels = made }
    }
    /// Where the reading of a held body goes, from its middle: 16 points outside its ring, on the side away from the nearest other
    /// body. Where the stage ends there or another body is in the way, it goes below, or to the free side closest to the first.
    private func reading(_ i: Int, _ ground: CGSize) -> StagePoint {
        let at = bodies.bodies[i].at, others = bodies.bodies.indices.filter { $0 != i && !bodies.isAway($0) }
        /// As near as its closest point is 16 points off the ring. Its corners may reach into the curve.
        func off(_ way: StagePoint) -> StagePoint {
            let clear = bodies.reach(i) + 16
            var near = 0.0, far = clear + ground.width / 2 + ground.height / 2
            for _ in 0..<20 {
                let middle = (near + far) / 2, p = way * middle
                if StagePoint(max(0, abs(p.x) - ground.width / 2), max(0, abs(p.y) - ground.height / 2)).size < clear { near = middle } else { far = middle }
            }
            return way * far
        }
        func fits(_ p: StagePoint) -> Bool { abs(at.x + p.x) + ground.width / 2 <= bodies.half.x && abs(at.y + p.y) + ground.height / 2 <= bodies.half.y }
        /// How far the drawings of the others are from it. Below zero it lies on one.
        func room(_ p: StagePoint) -> Double {
            others.map { let b = bodies.bodies[$0].at - at - p; return StagePoint(max(0, abs(b.x) - ground.width / 2), max(0, abs(b.y) - ground.height / 2)).size - extent($0) }.min() ?? 1
        }
        let nearest = others.map { at - bodies.bodies[$0].at }.min { $0.size < $1.size }
        let away = nearest.flatMap { $0.size > 1 ? $0 / $0.size : nil } ?? StagePoint(0, 1)
        let around = (0..<16).map { StagePoint(cos(Double($0) * .pi / 8), sin(Double($0) * .pi / 8)) }.sorted { ($0 - away).size < ($1 - away).size }
        let places = ([away, StagePoint(0, 1)] + around).map(off), inside = places.filter(fits)
        if let place = inside.first(where: { room($0) > 0 }) ?? inside.max(by: { room($0) < room($1) }) { return place }
        // A very small window: as far in as it has to be.
        let most = StagePoint(max(0, bodies.half.x - ground.width / 2), max(0, bodies.half.y - ground.height / 2)), p = at + places[1]
        return StagePoint(min(most.x, max(-most.x, p.x)), min(most.y, max(-most.y, p.y))) - at
    }
    /// How far up and down its drawing goes.
    private func extent(_ i: Int) -> Double { [66, 82, 50, 70][i] * bodies.scale(i) }

    func describe(_ i: Int) -> String {
        let name = bodies.bodies[i].part.name.uppercased()
        if bodies.isAway(i) { return name + "   GONE" }
        let dB = (bodies.decibels(i) * 10).rounded() / 10
        return name + "   \(dB < 0 ? "−" : "+")\(abs(dB).formatted(.number.precision(.fractionLength(1)))) dB   " + side(i).uppercased() + (bodies.alone == i ? "   ALONE" : "")
    }
    private func side(_ i: Int) -> String {
        // At the listener there is no side.
        if bodies.bodies[i].at.size < 0.06 * min(bodies.half.x, bodies.half.y) { return "center" }
        let angle = Int(bodies.angle(i).rounded())
        return abs(angle) < 8 ? "front" : abs(angle) > 172 ? "behind" : (angle < 0 ? "left " : "right ") + "\(abs(angle))°"
    }
    /// For VoiceOver.
    func spoken(_ i: Int) -> String {
        if bodies.isAway(i) { return "gone" }
        let dB = (bodies.decibels(i) * 10).rounded() / 10
        return "\(dB < 0 ? "minus" : "plus") \(abs(dB).formatted()) decibels, " + side(i).replacing("°", with: " degrees")
    }
}
