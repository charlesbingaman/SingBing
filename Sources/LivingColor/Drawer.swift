import AppKit
import QuartzCore
import Synchronization

/// Draws the frames of one surface on a thread of its own, so that the picture keeps moving evenly while the
/// app is busy with its lists and pages. The surface says what to draw and when.
final class Drawer: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Written on the main thread, read once a frame.
    struct Scene: Sendable {
        var input: LivingInput
        var subject: Painter.Subject
        var isBehindText = false, isStill = false
        var scale: Float = 2
        /// The brightest the screen can show now, beside white.
        var possible = 1.0
    }
    let scene: Mutex<Scene>
    private let sound = Mutex<(levels: [Float]?, time: Double, isAsked: Bool)>((nil, 0, false))
    private let count = Mutex(0)
    private let painter: Painter
    /// Asks the main thread what is heard.
    private let ask: @Sendable () -> Void
    var framesDrawn: Int { count.withLock { $0 } }

    // Only touched on the drawing thread.
    private var link: CAMetalDisplayLink?
    private var clockwork = Clockwork()
    private var last: Double?
    private var headroom = 1.0

    init(_ painter: Painter, _ scene: Scene, ask: @escaping @Sendable () -> Void) {
        self.painter = painter
        self.scene = Mutex(scene)
        self.ask = ask
    }

    func attach(to layer: CAMetalLayer) {
        nonisolated(unsafe) let layer = layer
        Self.perform { [self] in
            link?.invalidate()
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self
            link.preferredFrameLatency = 2
            link.isPaused = true
            link.add(to: .current, forMode: .default)
            self.link = link
        }
    }
    func detach() { Self.perform { [self] in link?.invalidate(); link = nil } }
    func run(_ rate: CAFrameRateRange) {
        Self.perform { [self] in
            guard let link else { return }
            if link.preferredFrameRateRange != rate { link.preferredFrameRateRange = rate }
            if link.isPaused { last = nil; link.isPaused = false }
        }
    }
    func rest() { Self.perform { [self] in link?.isPaused = true } }

    /// The answer to `ask`. A single missing answer changes nothing, so the picture doesn't jump to other levels and back.
    func hear(_ levels: [Float]?) {
        let now = CACurrentMediaTime()
        sound.withLock {
            if levels != nil { ($0.levels, $0.time) = (levels, now) } else if now - $0.time > 0.3 { $0.levels = nil }
            $0.isAsked = false
        }
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let scene = scene.withLock { $0 }, now = update.targetPresentationTimestamp
        var levels: [Float]?
        if scene.subject != .field && !scene.isStill && scene.input.isPlaying {
            let mustAsk = sound.withLock { sound in
                levels = sound.levels
                defer { sound.isAsked = true }
                return !sound.isAsked
            }
            if mustAsk { ask() }
        }
        let drawable = update.drawable, texture = drawable.texture, hdr = texture.pixelFormat == Painter.bright
        let size = SIMD2(Double(texture.width), Double(texture.height)) / Double(scene.scale)
        clockwork.step(scene.input, time: scene.input.position(now), elapsed: last.map { now - $0 } ?? 1 / 60, levels: levels, isStill: scene.isStill,
                       size: scene.subject == .strings ? size : nil)
        last = now
        count.withLock { $0 += 1 }
        let possible = hdr ? max(1, scene.possible) : 1
        // Up gently, down at once, so that nothing clips.
        headroom = min(possible, headroom + (possible - headroom) * 0.03)
        painter.draw(scene.subject, clockwork.frame, on: .init(size: [Float(texture.width), Float(texture.height)], scale: scene.scale,
                                                               headroom: Float(headroom), isBehindText: scene.isBehindText, isLinear: hdr), into: texture, presenting: drawable)
        if clockwork.isSettled { link.isPaused = true }
    }

    // MARK: The thread

    private static func perform(_ work: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(loop.value, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(loop.value)
    }
    private struct Loop: @unchecked Sendable { let value: CFRunLoop }
    private static let loop: Loop = {
        let ready = DispatchSemaphore(value: 0), made = Mutex<Loop?>(nil)
        let thread = Thread {
            made.withLock { $0 = Loop(value: CFRunLoopGetCurrent()) }
            // Without a source the loop would end at once.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            ready.signal()
            while true { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
        }
        thread.name = "Living color"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return made.withLock { $0! }
    }()
}
