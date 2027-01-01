import AppKit
import IOKit.ps
import QuartzCore

/// One Metal layer and the clock that drives it. The clock only runs while something moves and can be seen.
@MainActor final class Surface: NSView {
    var input: LivingInput { didSet { wake() } }
    var subject: Painter.Subject { didSet { if subject != oldValue { prepare(); wake() } } }
    var isBehindText = false { didSet { if isBehindText != oldValue { wake() } } }
    var levels: @MainActor () -> [Float]? = { nil }
    /// From the system's Reduce Motion.
    var isStill = false { didSet { if isStill != oldValue { wake() } } }

    private(set) var framesDrawn = 0
    private var clockwork = Clockwork()
    private var painter: Painter?
    private var link: CAMetalDisplayLink?
    private var last: Double?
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

    private var wantsHDR: Bool { subject != .field && input.hdr && !isBehindText && (window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1 }

    private func prepare() {
        guard let painter else { return }
        let hdr = wantsHDR
        metal.device = painter.device
        let format = hdr ? Painter.bright : Painter.plain
        if metal.pixelFormat != format { metal.pixelFormat = format }
        metal.colorspace = CGColorSpace(name: hdr ? CGColorSpace.extendedLinearSRGB : CGColorSpace.sRGB)
        metal.preferredDynamicRange = hdr ? .high : .standard
        resize()
    }

    private func resize() {
        // The field has no edges, so a pixel for every point is enough, a quarter of the work.
        let scale = subject == .field ? 1 : window?.backingScaleFactor ?? 2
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
        let saves = Self.savesPower
        link.preferredFrameRateRange = subject == .field ? CAFrameRateRange(minimum: 20, maximum: 30, preferred: saves ? 24 : 30)
            : saves ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        if link.isPaused { last = nil }
        link.isPaused = false
    }
    private func rest() {
        link?.isPaused = true
        last = nil
    }

    private static var savesPower: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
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
        let headroom = hdr ? Float(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1) : 1
        painter.draw(subject, clockwork.frame, on: .init(size: [Float(texture.width), Float(texture.height)], scale: Float(metal.contentsScale),
                                                         headroom: max(1, headroom), isBehindText: isBehindText, isLinear: hdr), into: texture, presenting: drawable)
        if clockwork.isSettled { rest() }
    }
}
