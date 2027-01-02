import AppKit
import QuartzCore

/// One Metal layer. Its drawer only runs while something moves and can be seen.
@MainActor final class Surface: NSView {
    var input: LivingInput { didSet { wake() } }
    var subject: Painter.Subject { didSet { if subject != oldValue { prepare(); wake() } } }
    var isBehindText = false { didSet { if isBehindText != oldValue { wake() } } }
    /// A small live picture beside the settings: 30 frames a second are enough.
    var isMiniature = false { didSet { if isMiniature != oldValue { wake() } } }
    /// The layer cuts its own corners.
    var corner = 0.0 { didSet { if corner != oldValue { round() } } }
    var levels: @MainActor () -> [Float]? = { nil }
    /// From the system's Reduce Motion.
    var isStill = false { didSet { if isStill != oldValue { wake() } } }

    var framesDrawn: Int { drawer?.framesDrawn ?? 0 }
    private var painter: Painter?
    private var drawer: Drawer?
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

    private func round() {
        metal.cornerRadius = corner
        metal.cornerCurve = .continuous
        metal.masksToBounds = corner > 0
        metal.isOpaque = corner == 0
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
    override func viewDidHide() { super.viewDidHide(); drawer?.rest() }
    override func viewDidUnhide() { super.viewDidUnhide(); wake() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for token in watching { NotificationCenter.default.removeObserver(token) }
        watching = []
        drawer?.detach()
        guard let window else { return }
        func watch(_ name: Notification.Name, _ object: Any?) {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            })
        }
        watch(NSWindow.didChangeOcclusionStateNotification, window)
        watch(.NSProcessInfoPowerStateDidChange, nil)
        // The screen's headroom changes with its brightness and the light in the room.
        watch(NSApplication.didChangeScreenParametersNotification, nil)
        connect()
    }

    private func connect() {
        guard let painter, window != nil else { return }
        prepare()
        if drawer == nil {
            drawer = Drawer(painter, scene) { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.answer() } }
            }
        }
        drawer?.attach(to: metal)
        wake()
    }

    private var scene: Drawer.Scene {
        .init(input: input, subject: subject, isBehindText: isBehindText, isStill: isStill, scale: Float(metal.contentsScale),
              possible: Double(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1))
    }

    private func answer() {
        drawer?.hear(levels())
        if let possible = window?.screen?.maximumExtendedDynamicRangeColorComponentValue { drawer?.scene.withLock { $0.possible = Double(possible) } }
    }

    private var isSeen: Bool { window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor && bounds.width > 1 && bounds.height > 1 }

    private func wake() {
        guard let drawer, window != nil else { return }
        drawer.scene.withLock { $0 = scene }
        guard isSeen else { return drawer.rest() }
        if (metal.pixelFormat == Painter.bright) != wantsHDR { prepare() }
        // Full smoothness while it can be seen, also on battery. Only Low Power Mode asks for less.
        let saves = ProcessInfo.processInfo.isLowPowerModeEnabled
        let rate = switch (subject == .field, saves) {
        case _ where isMiniature: CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        case (true, true): CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        // The background is slow and soft, where 60 and 120 look the same.
        case (true, false), (false, true): CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        case (false, false): CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        }
        drawer.run(rate)
    }
}
