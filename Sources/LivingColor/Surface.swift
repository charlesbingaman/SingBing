import AppKit
import QuartzCore

/// One Metal layer and the clock that drives it. The clock only runs while something moves and can be seen.
@MainActor final class Surface: NSView {
    var input: LivingInput { didSet { wake() } }
    var subject: Painter.Subject { didSet { if subject != oldValue { prepare(); wake() } } }
    var isBehindText = false { didSet { if isBehindText != oldValue { wake() } } }
    /// A small live picture beside the settings: 30 frames a second are enough.
    var isMiniature = false { didSet { if isMiniature != oldValue { wake() } } }
    var levels: @MainActor () -> [Float]? = { nil }
    /// From the system's Reduce Motion.
    var isStill = false { didSet { if isStill != oldValue { wake() } } }

    private(set) var framesDrawn = 0
    private var clockwork = Clockwork()
    private var painter: Painter?
    private var link: CAMetalDisplayLink?
    private var last: Double?
    /// How bright the screen can be now, beside white. It changes in steps, the picture follows smoothly.
    private(set) var headroom = 1.0
    private var watching: [any NSObjectProtocol] = []
    private var metal: CAMetalLayer { layer as! CAMetalLayer }

    init(input: LivingInput, subject: Painter.Subject) {
        (self.input, self.subject) = (input, subject)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        Task { [weak self] in
            let painter = await Painter.shared.value
            self?.painter = painter
            self?.prepare()
            self?.connect()
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.backgroundColor = .black
        return layer
    }
    // Only a picture: clicks go to what lies above or below.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    private var wantsHDR: Bool { subject != .field && input.hdr && !isBehindText && !isMiniature && !ProcessInfo.processInfo.isLowPowerModeEnabled && (window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1 }

    private func prepare() {
        guard let painter else { return }
        let hdr = wantsHDR
        metal.device = painter.device
        let format = hdr ? Painter.bright : Painter.plain
        if metal.pixelFormat != format { metal.pixelFormat = format }
        metal.colorspace = CGColorSpace(name: hdr ? CGColorSpace.extendedLinearSRGB : CGColorSpace.sRGB)
        metal.preferredDynamicRange = hdr ? .high : .standard
        // Without this the system keeps the screen at white, whatever the line above asks for.
        metal.contentsHeadroom = hdr ? CGFloat(Painter.brightest) : 0
        resize()
    }

    private func resize() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        if metal.drawableSize != size { metal.drawableSize = size }
    }

    override func layout() {
        super.layout()
        resize()
        wake()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        prepare()
        wake()
    }
    override func viewDidHide() { super.viewDidHide(); rest() }
    override func viewDidUnhide() { super.viewDidUnhide(); wake() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for token in watching { NotificationCenter.default.removeObserver(token) }
        watching = []
        link?.invalidate()
        link = nil
        guard let window else { return }
        func watch(_ name: Notification.Name, _ object: Any?) {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            })
        }
        watch(NSWindow.didChangeOcclusionStateNotification, window)
        watch(.NSProcessInfoPowerStateDidChange, nil)
        connect()
    }

    private func connect() {
        guard link == nil, painter != nil, window != nil else { return }
        prepare()
        let link = CAMetalDisplayLink(metalLayer: metal)
        link.delegate = self
        link.preferredFrameLatency = 2
        link.add(to: .main, forMode: .common)
        self.link = link
        wake()
    }

    private var isSeen: Bool { window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor && bounds.width > 1 && bounds.height > 1 }

    private func wake() {
        guard let link else { return }
        guard isSeen else { return rest() }
        if (metal.pixelFormat == Painter.bright) != wantsHDR { prepare() }
        // Full smoothness while it can be seen, also on battery. Only Low Power Mode asks for less.
        let saves = ProcessInfo.processInfo.isLowPowerModeEnabled
        link.preferredFrameRateRange = switch (subject == .field, saves) {
        case _ where isMiniature: CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        case (true, true): CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        // The background is slow and soft, where 60 and 120 look the same.
        case (true, false), (false, true): CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        case (false, false): CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        }
        if link.isPaused { last = nil }
        link.isPaused = false
    }
    private func rest() {
        link?.isPaused = true
        last = nil
    }
}

extension Surface: @preconcurrency CAMetalDisplayLinkDelegate {
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard let painter else { return }
        guard isSeen else { return rest() }
        let now = update.targetPresentationTimestamp
        clockwork.step(input, time: input.position(now), elapsed: last.map { now - $0 } ?? 1 / 60, levels: subject == .field ? nil : levels(), isStill: isStill)
        last = now
        framesDrawn += 1
        let drawable = update.drawable, texture = drawable.texture, hdr = texture.pixelFormat == Painter.bright
        let possible = hdr ? max(1, window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1) : 1
        // Up gently, down at once, so that nothing clips.
        headroom = min(possible, headroom + (possible - headroom) * 0.03)
        painter.draw(subject, clockwork.frame, on: .init(size: [Float(texture.width), Float(texture.height)], scale: Float(metal.contentsScale),
                                                         headroom: Float(max(1, headroom)), isBehindText: isBehindText, isLinear: hdr), into: texture, presenting: drawable)
        if clockwork.isSettled { rest() }
    }
}
