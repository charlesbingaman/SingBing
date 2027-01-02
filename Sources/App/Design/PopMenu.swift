import AppKit
import LivingColor
import SwiftUI

/// One line of a menu, or the line between two groups.
struct PopItem {
    var title = ""
    var symbol: String?
    var shortcut: String?
    var isDestructive = false, isDisabled = false, isChecked = false, isDivider = false
    /// The first line of a menu on streamed music: only says so, with the mark before it.
    var isSource = false
    var children: [PopItem] = []
    var action: @MainActor () -> Void = {}

    @MainActor static let divider = PopItem(isDivider: true)
    private init(isDivider: Bool) { self.isDivider = isDivider }
    init(_ title: String, symbol: String? = nil, shortcut: String? = nil, isDestructive: Bool = false, isDisabled: Bool = false, isChecked: Bool = false, action: @escaping @MainActor () -> Void) {
        (self.title, self.symbol, self.shortcut, self.isDestructive, self.isDisabled, self.isChecked, self.action) = (title, symbol, shortcut, isDestructive, isDisabled, isChecked, action)
    }
    /// For the top of a menu, and nothing for the person's own files.
    @MainActor static func source(_ source: MusicSource?) -> [PopItem] {
        guard let source else { return [] }
        var line = PopItem(source.headline, isDisabled: true) {}
        line.isSource = true
        return [line, .divider]
    }
    /// A menu beside the menu.
    init(_ title: String, symbol: String? = nil, @PopItems items: () -> [PopItem]) { (self.title, self.symbol, children) = (title, symbol, items()) }

    var canBeChosen: Bool { !isDivider && !isDisabled }
}

@resultBuilder enum PopItems {
    static func buildExpression(_ one: PopItem) -> [PopItem] { [one] }
    static func buildExpression(_ some: [PopItem]) -> [PopItem] { some }
    static func buildBlock(_ parts: [PopItem]...) -> [PopItem] { parts.flatMap(\.self) }
    static func buildOptional(_ part: [PopItem]?) -> [PopItem] { part ?? [] }
    static func buildEither(first: [PopItem]) -> [PopItem] { first }
    static func buildEither(second: [PopItem]) -> [PopItem] { second }
    static func buildArray(_ parts: [[PopItem]]) -> [PopItem] { parts.flatMap(\.self) }
}

/// The open menu. SingBing draws it itself, because the Mac's own brings its blue and its look into the window.
@MainActor @Observable final class PopMenu {
    static let shared = PopMenu()

    struct Level: Identifiable {
        let id = UUID()
        let items: [PopItem]
        /// The pointer, or the control it belongs to, in the window's frame.
        let anchor: CGRect
        var isBeside = false, isTouch = false
        var width = 0.0
        /// The line under the pointer or the arrow keys.
        var lit: Int?
    }
    /// The menu, and the one beside it if a line of it has more.
    private(set) var levels: [Level] = []
    /// The window it was asked from. The others don't show it.
    private(set) var home = Windows.main
    /// What it was opened from, which stays lit.
    private(set) var owner: UUID?
    /// Where the lines with a menu of their own are.
    @ObservationIgnored var lines: [UUID: [Int: CGRect]] = [:]
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var typed = (text: "", at: 0.0)
    @ObservationIgnored private var wait: Task<Void, Never>?

    /// An event that a test sends by hand, which the app doesn't know as its current one.
    @ObservationIgnored var eventForTests: NSEvent?

    var isOpen: Bool { !levels.isEmpty }

    func open(_ items: [PopItem], at anchor: CGRect, from owner: UUID, isTouch: Bool = false, width: Double = 0, in home: Windows = .main) {
        guard items.contains(where: { !$0.isDivider }) else { return close() }
        wait?.cancel()
        self.home = home
        lines = [:]
        typed = ("", 0)
        Tips.shared.stop()
        withAnimation(DS.Motion.hover) { self.owner = owner; levels = [Level(items: items, anchor: anchor, isTouch: isTouch, width: width)] }
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in MainActor.assumeIsolated { PopMenu.shared.answer(event) } ? nil : event }
        }
    }
    func close() {
        wait?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isOpen { withAnimation(DS.Motion.hover) { levels = []; owner = nil } }
    }

    func choose(_ line: Int, in level: UUID) {
        guard let at = levels.firstIndex(where: { $0.id == level }), levels[at].items.indices.contains(line), levels[at].items[line].canBeChosen else { return }
        let item = levels[at].items[line]
        if !item.children.isEmpty { return openChildren(of: line, in: at) }
        close()
        item.action()
    }

    /// The pointer came to a line. A menu beside it opens once the pointer rests.
    func point(at line: Int, in level: UUID) {
        guard let at = levels.firstIndex(where: { $0.id == level }), levels[at].items.indices.contains(line) else { return }
        light(line, in: at)
        wait?.cancel()
        wait = Task {
            guard (try? await Task.sleep(for: .seconds(DS.Motion.submenuWait))) != nil, levels.indices.contains(at), levels[at].id == level, levels[at].lit == line else { return }
            if levels[at].items[line].children.isEmpty { closeBeside(at) } else { openChildren(of: line, in: at) }
        }
    }
    private func light(_ line: Int?, in at: Int) { if levels[at].lit != line { levels[at].lit = line } }
    private func closeBeside(_ at: Int) { if levels.count > at + 1 { withAnimation(DS.Motion.hover) { levels.removeSubrange((at + 1)...) } } }
    private func openChildren(of line: Int, in at: Int) {
        guard let frame = lines[levels[at].id]?[line] else { return }
        if levels.count > at + 1, levels[at + 1].anchor == frame { return }
        // In one step: see `fullScreenVisualizer`.
        withAnimation(DS.Motion.hover) {
            closeBeside(at)
            light(line, in: at)
            levels.append(Level(items: levels[at].items[line].children, anchor: frame, isBeside: true, isTouch: levels[at].isTouch))
        }
    }

    // MARK: Keys

    /// - Returns: whether the menu took the key. While it is open, it takes all but those with Command.
    func answer(_ event: NSEvent) -> Bool {
        guard isOpen else { return false }
        if event.modifierFlags.contains(.command) { close(); return false }
        let at = levels.count - 1, level = levels[at]
        switch event.keyCode {
        case 53: close()
        case 125: step(1, from: level.lit ?? -1)
        case 126: step(-1, from: level.lit ?? level.items.count)
        case 115: step(1, from: -1)
        case 119: step(-1, from: level.items.count)
        case 123: if at > 0 { closeBeside(at - 1) }
        case 124: if let line = level.lit, !level.items[line].children.isEmpty { choose(line, in: level.id); if levels.count > at + 1 { step(1, from: -1) } }
        case 36, 76: choose(level)
        // Within a word that is being typed, Space is a letter.
        case 49 where event.timestamp - typed.at > 1: choose(level)
        default: type(event)
        }
        return true
    }
    private func choose(_ level: Level) {
        guard let line = level.lit else { return }
        let count = levels.count
        choose(line, in: level.id)
        if levels.count > count { step(1, from: -1) }
    }
    private func step(_ way: Int, from start: Int) {
        let at = levels.count - 1, items = levels[at].items
        var next = start + way
        while items.indices.contains(next), !items[next].canBeChosen { next += way }
        if items.indices.contains(next) { light(next, in: at) }
    }
    /// The first letters of a line go to it.
    private func type(_ event: NSEvent) {
        guard let new = event.characters?.lowercased(), !new.isEmpty, new.allSatisfy({ $0.isLetter || $0.isNumber || $0.isPunctuation || $0 == " " }) else { return }
        typed = (event.timestamp - typed.at > 1 ? new : typed.text + new, event.timestamp)
        let at = levels.count - 1
        if let line = levels[at].items.firstIndex(where: { $0.canBeChosen && $0.title.lowercased().hasPrefix(typed.text) }) { light(line, in: at) }
    }
}

extension EnvironmentValues {
    /// The menu of this row or cover is open.
    @Entry var menuIsOpen = false
    /// The window a view is in, so that a menu opens there.
    @Entry var home = Windows.main
}

extension View {
    /// A menu for a right click, a Control-click and a finger that rests. `light` is the shape of the fill that it
    /// keeps meanwhile. Nil if it shows that itself with `MenuLight`.
    /// - Parameter isRow: a line of a list, where a finger rests longer, because it may also want to scroll or to lift it.
    func popMenu(isRow: Bool, light: AnyShape? = .corners(DS.Radius.row), @PopItems _ items: @escaping @MainActor () -> [PopItem]) -> some View { modifier(PopMenuOpener(isRow: isRow, light: light, items: items)) }
}

private struct PopMenuOpener: ViewModifier {
    let isRow: Bool
    let light: AnyShape?
    let items: @MainActor () -> [PopItem]
    @Environment(\.home) private var home
    @State private var id = UUID()
    func body(content: Content) -> some View {
        let isOpen = PopMenu.shared.owner == id
        content
            .environment(\.menuIsOpen, isOpen)
            .overlay { if let light, isOpen { light.fill(DS.Ink.fill).allowsHitTesting(false).accessibilityHidden(true).transition(.opacity) } }
            .overlay { RightClicks { PopMenu.shared.open(items(), at: CGRect(origin: $0, size: .zero), from: id, in: home) }.accessibilityHidden(true) }
            // Before the button's own tap, or lifting the finger would also press the button.
            .highPriorityGesture(LongPressGesture(minimumDuration: isRow ? DS.Motion.holdRow : DS.Motion.hold, inputKinds: .directTouch).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global, inputKinds: .directTouch)).onChanged { value in
                guard case .second(true, let touch?) = value, PopMenu.shared.owner != id else { return }
                PopMenu.shared.open(items(), at: CGRect(origin: touch.startLocation, size: .zero), from: id, isTouch: true, in: home)
            })
            .accessibilityActions { MenuActions(items: items) }
    }
}

/// The same choices for VoiceOver, without the menu.
private struct MenuActions: View {
    let items: @MainActor () -> [PopItem]
    var body: some View {
        let all = items().flatMap { $0.children.isEmpty ? [$0] : $0.children }.filter(\.canBeChosen)
        ForEach(Array(all.enumerated()), id: \.offset) { _, item in Button(item.title) { item.action() } }
    }
}

/// The fill of a row or a cover whose menu is open.
struct MenuLight: View {
    let shape: AnyShape
    @Environment(\.menuIsOpen) private var isOpen
    var body: some View { shape.fill(DS.Ink.fill).opacity(isOpen ? 1 : 0).animation(DS.Motion.hover, value: isOpen).allowsHitTesting(false).accessibilityHidden(true) }
}

/// Lies over a row and is there only for right clicks and Control-clicks. All else goes through to the row.
private struct RightClicks: NSViewRepresentable {
    let open: (CGPoint) -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) { pad.open = open }

    final class Pad: NSView {
        var open: (CGPoint) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = PopMenu.shared.eventForTests ?? NSApp.currentEvent, super.hitTest(point) != nil else { return nil }
            return switch event.type {
            case .rightMouseDown, .rightMouseDragged, .rightMouseUp: self
            case .leftMouseDown, .leftMouseDragged, .leftMouseUp: event.modifierFlags.contains(.control) ? self : nil
            default: nil
            }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func rightMouseDown(with event: NSEvent) { show(event) }
        override func mouseDown(with event: NSEvent) { show(event) }
        private func show(_ event: NSEvent) { if let point = window?.point(of: event) { open(point) } }
    }
}

extension NSWindow {
    /// Where an event is in SwiftUI's frame of the window, which begins at the top.
    func point(of event: NSEvent) -> CGPoint { CGPoint(x: event.locationInWindow.x, y: (contentView?.bounds.height ?? frame.height) - event.locationInWindow.y) }
}

// MARK: How it looks

/// The open menu, above everything else in the window it was asked from.
struct PopMenuLayer: View {
    private let menu = PopMenu.shared
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.appearsActive) private var isFront
    @Environment(\.home) private var home
    var body: some View {
        let isHere = menu.home == home
        ZStack(alignment: .topLeading) {
            if isHere, menu.isOpen { Outside { menu.close() }.accessibilityHidden(true) }
            Beside {
                ForEach(isHere ? menu.levels : []) { level in
                    MenuPanel(level: level).layoutValue(key: Anchor.self, value: Anchored(frame: level.anchor, isBeside: level.isBeside))
                        .transition(isStill ? .opacity : .scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
                }
            }
        }
        .onChange(of: isFront) { if !isFront { close() } }
        .onDisappear(perform: close)
    }
    private func close() { if menu.home == home { menu.close() } }
}

/// Everything beside the menu: a press closes it, and nothing below it scrolls.
private struct Outside: NSViewRepresentable {
    let close: () -> Void
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ pad: Pad, context: Context) { pad.close = close }
    final class Pad: NSView {
        var close: () -> Void = {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { close() }
        override func rightMouseDown(with event: NSEvent) { close() }
        override func scrollWheel(with event: NSEvent) {}
    }
}

private struct Anchored { var frame = CGRect.zero, isBeside = false }
private struct Anchor: LayoutValueKey { static let defaultValue = Anchored() }

/// Puts each menu at its anchor, and on the other side of it where the window ends.
private struct Beside: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let anchor = view[Anchor.self], size = view.sizeThatFits(.unspecified)
            let place = PopMenu.place(size, at: anchor.frame, isBeside: anchor.isBeside, in: bounds.size)
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: ProposedViewSize(size))
        }
    }
}

extension PopMenu {
    nonisolated static func place(_ size: CGSize, at anchor: CGRect, isBeside: Bool, in window: CGSize) -> CGPoint {
        let edge = DS.Size.menuEdge, gap = anchor.height > 0 ? DS.Space.xs : 0
        var x = isBeside ? anchor.maxX + 2 : anchor.minX, y = isBeside ? anchor.minY - 6 : anchor.maxY + gap
        if x + size.width > window.width - edge { x = isBeside ? anchor.minX - 2 - size.width : anchor.maxX - size.width }
        if y + size.height > window.height - edge { y = isBeside ? window.height - edge - size.height : anchor.minY - size.height - gap }
        return CGPoint(x: min(max(x, edge), max(window.width - edge - size.width, edge)), y: min(max(y, edge), max(window.height - edge - size.height, edge)))
    }
}

private struct MenuPanel: View {
    let level: PopMenu.Level
    var body: some View {
        let hasChecks = level.items.contains(where: \.isChecked), hasSymbols = level.items.contains { $0.symbol != nil }
        Lines(least: max(level.width - 12, 168)) {
            ForEach(Array(level.items.enumerated()), id: \.offset) { i, item in
                if item.isDivider { Rectangle().fill(DS.Ink.line).frame(height: 1).padding(.vertical, 6) } else {
                    Line(item: item, line: i, level: level, hasChecks: hasChecks, hasSymbols: hasSymbols)
                }
            }
        }
        .padding(6)
        .background(MenuGround())
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape) { PopMenu.shared.close() }
    }
}

/// All lines as wide as the widest, which is never wider than a menu may be.
private struct Lines: Layout {
    let least: Double
    private func width(_ subviews: Subviews) -> Double { min(max(least, subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0), DS.Size.menuWidth) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(subviews)
        return CGSize(width: width, height: subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: width, height: nil)).height })
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for view in subviews {
            let size = ProposedViewSize(width: bounds.width, height: nil)
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: size)
            y += view.sizeThatFits(size).height
        }
    }
}

private struct MenuGround: View {
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    var body: some View {
        let shape = RoundedRectangle(DS.Radius.row)
        // Nearly opaque, because text must never stand on text.
        shape.fill(DS.Ink.solid.opacity(isOpaque ? 1 : 0.9)).glassEffect(isOpaque ? .identity : .regular, in: shape)
            .overlay(shape.strokeBorder(DS.Ink.edge, lineWidth: 1)).shadow(color: .black.opacity(0.55), radius: 20, y: 18)
    }
}

private struct Line: View {
    let item: PopItem
    let line: Int
    let level: PopMenu.Level
    let hasChecks: Bool, hasSymbols: Bool
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button { PopMenu.shared.choose(line, in: level.id) } label: {
            HStack(spacing: 10) {
                if hasChecks { Image(systemName: "checkmark").font(DS.Font.strong).foregroundStyle(scheme.accentColor).opacity(item.isChecked ? 1 : 0).frame(width: 18) }
                if item.isSource { SourceSymbol(size: 14, ink: DS.Ink.primary).frame(width: hasSymbols ? 22 : nil) }
                else if hasSymbols { Image(systemName: item.symbol ?? "circle").font(.system(size: 18)).foregroundStyle(item.isDestructive ? DS.Ink.error : DS.Ink.secondary).opacity(item.symbol == nil ? 0 : 1).frame(width: 22) }
                Text(item.title).font(DS.Font.body).foregroundStyle(item.isDestructive ? DS.Ink.error : DS.Ink.primary).lineLimit(1)
                Spacer(minLength: DS.Space.l)
                if let shortcut = item.shortcut { Text(shortcut).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).fixedSize() }
                if !item.children.isEmpty { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(DS.Ink.tertiary) }
            }
            .padding(.horizontal, 10).frame(height: level.isTouch ? DS.Size.touch : DS.Size.menuItem)
        }
        .buttonStyle(LineStyle(isLit: level.lit == line && item.canBeChosen)).disabled(item.isDisabled).focusable(false)
        .onHover { if $0 { PopMenu.shared.point(at: line, in: level.id) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if !item.children.isEmpty { PopMenu.shared.lines[level.id, default: [:]][line] = $0 } }
        .accessibilityLabel(item.title).accessibilityAddTraits(item.isChecked ? .isSelected : [])
    }
}
private struct LineStyle: ButtonStyle {
    let isLit: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var isStill
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(DS.Radius.item).fill(.white.opacity(DS.Light.of(isHovered: isLit, isPressed: configuration.isPressed, isSelected: false))))
            .contentShape(Rectangle()).scaleEffect(configuration.isPressed && !isStill ? DS.Depth.row : 1).opacity(isEnabled ? 1 : 0.38)
    }
}

/// One choice of several, in a capsule that shows the one that holds. The others are in a menu below it.
struct PopUpButton<Value: Hashable>: View {
    /// For VoiceOver.
    let title: String
    let options: [(Value, String)]
    let selected: Value
    /// A line below the first one, which isn't one of the others but stands for none of them.
    var setsFirstApart = false
    let choose: (Value) -> Void
    @Environment(\.home) private var home
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    var body: some View {
        let isOpen = PopMenu.shared.owner == id, name = options.first { $0.0 == selected }?.1 ?? ""
        Button(action: open) {
            HStack(spacing: DS.Space.s) {
                Text(name).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundStyle(DS.Ink.secondary).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .font(DS.Font.strong).foregroundStyle(DS.Ink.primary).padding(.horizontal, DS.Space.n).frame(height: DS.Size.touch)
        }
        .buttonStyle(PressStyle(kind: .tonal, shape: AnyShape(Capsule(style: .circular))))
        .animation(DS.Motion.hover, value: isOpen)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .accessibilityLabel(title).accessibilityValue(name)
        .accessibilityActions { ForEach(options, id: \.0) { value, name in if value != selected { Button(name) { choose(value) } } } }
    }
    private func open() {
        var items = options.map { value, name in PopItem(name, isChecked: value == selected) { choose(value) } }
        if setsFirstApart, items.count > 1 { items.insert(.divider, at: 1) }
        PopMenu.shared.open(items, at: frame, from: id, width: frame.width, in: home)
    }
}
