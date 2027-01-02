import AppKit
import SwiftUI

/// The words that come when the pointer rests on a control. One for each window that draws its own.
@MainActor @Observable final class Tips {
    static let shared = Tips()

    struct Tip: Equatable {
        let words: String
        let shortcut: String?
        /// The control, in the window's frame.
        var frame: CGRect
        /// The mark of streamed music has a note with a headline instead of words.
        var source: MusicSource?
    }
    private(set) var shown: Tip?
    @ObservationIgnored private var current: (id: UUID, tip: Tip, pointer: CGPoint)?
    /// It was seen or the control was pressed. It comes again only after the pointer was elsewhere.
    @ObservationIgnored private var isSpent = false
    /// It was pressed open, and stays when the pointer leaves.
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var moved = ContinuousClock.now
    @ObservationIgnored private var wait: Task<Void, Never>?
    @ObservationIgnored private var monitor: Any?
    /// When the Escape was pressed that closed a tip, so that it does nothing else, whoever sees it first.
    @ObservationIgnored private var escaped = -1.0

    func hover(_ id: UUID, _ tip: Tip, at pointer: CGPoint) {
        guard !isHeld else { return }
        if let now = current, now.id == id {
            current?.tip = tip
            // A hand is never quite still.
            guard abs(pointer.x - now.pointer.x) + abs(pointer.y - now.pointer.y) > 2 else { return }
            current?.pointer = pointer
            moved = .now
            if shown != nil { spend() }
            return
        }
        // Of two that lie in each other the inner one speaks.
        if let now = current, now.tip.frame.contains(pointer), now.tip.frame.width * now.tip.frame.height < tip.frame.width * tip.frame.height { return }
        stop()
        current = (id, tip, pointer)
        (moved, isSpent) = (.now, false)
        watch()
        wait = Task { [weak self] in
            while let self, !self.isSpent, !Task.isCancelled {
                let end = self.moved + .seconds(self.current?.tip.source == nil ? DS.Motion.tipWait : DS.Motion.noteWait)
                if ContinuousClock.now < end { try? await Task.sleep(until: end, clock: .continuous); continue }
                withAnimation(DS.Motion.hover) { self.shown = self.current?.tip }
                return
            }
        }
    }
    /// The note of a mark that was pressed. It stays until a press elsewhere, a key or a scroll.
    func hold(_ source: MusicSource, at frame: CGRect) {
        stop()
        isHeld = true
        withAnimation(DS.Motion.hover) { shown = Tip(words: "", shortcut: nil, frame: frame, source: source) }
        watch()
    }
    func leave(_ id: UUID) { if !isHeld, current?.id == id { stop() } }
    func stop() {
        wait?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        (current, isHeld) = (nil, false)
        hide()
    }
    private func watch() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                if self?.takesEscape(event) == true { return true }
                self?.spend()
                return false
            } ? nil : event
        }
    }
    /// Escape closes a tip that can be seen, and only that.
    /// - Returns: whether the key was for the tip. Nobody else may answer it then.
    func takesEscape(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 53 else { return false }
        if event.timestamp == escaped { return true }
        guard shown != nil else { return false }
        escaped = event.timestamp
        spend()
        return true
    }
    private func spend() { if isHeld { stop() } else { isSpent = true; wait?.cancel(); hide() } }
    private func hide() { if shown != nil { withAnimation(DS.Motion.hover) { shown = nil } } }

    /// "Search (⌘K)" in two parts. Brackets with words in them stay where they are.
    nonisolated static func split(_ text: String) -> (words: String, shortcut: String?) {
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards) else { return (text, nil) }
        let key = text[open.upperBound...].dropLast()
        guard key.count <= 5, !key.contains(" ") else { return (text, nil) }
        return (String(text[..<open.lowerBound]), key.isEmpty ? nil : String(key))
    }
}

extension EnvironmentValues {
    /// Nil where a window shows none of its own. There a tip is the Mac's.
    @Entry var tips: Tips?
}

extension View {
    /// Words for a control when the pointer rests on it, and a hint for VoiceOver. A shortcut may also stand at the end in brackets.
    func tip(_ text: String, shortcut: String? = nil) -> some View { modifier(Tipped(text: text, shortcut: shortcut)) }
    /// A name on one line, whole when the pointer rests on it, but only where it is cut.
    func wholeName(_ name: String, _ font: Font) -> some View { self.font(font).lineLimit(1).modifier(CutName(name: name, font: font)) }
}

/// Measured only when the pointer comes, so that long lists pay nothing for it.
private struct CutName: ViewModifier {
    @MainActor final class Room { var width = 0.0 }
    let name: String, font: Font
    @Environment(\.fontResolutionContext) private var context
    @State private var room = Room()
    @State private var isCut = false
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Double.self) { $0.size.width } action: { room.width = $0 }
            .onHover { isOver in
                let isNow = isOver && NSAttributedString(string: name, attributes: [.font: font.resolve(in: context).ctFont]).size().width > room.width + 1
                if isNow != isCut { isCut = isNow }
            }
            .tip(isCut ? name : "")
    }
}

private struct Tipped: ViewModifier {
    /// Not state that is drawn, so that the pointer builds nothing anew.
    @MainActor final class Spot { var size = CGSize.zero, inside = CGPoint.zero }
    let text: String
    let shortcut: String?
    @Environment(\.tips) private var tips
    @State private var id = UUID()
    @State private var spot = Spot()
    func body(content: Content) -> some View {
        if let tips {
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { spot.size = $0 }
                .onContinuousHover(coordinateSpace: .global) { phase in
                    guard case .active(let point) = phase, !text.isEmpty else { return tips.leave(id) }
                    let (words, key) = Tips.split(text)
                    tips.hover(id, .init(words: words, shortcut: shortcut ?? key, frame: CGRect(origin: CGPoint(x: point.x - spot.inside.x, y: point.y - spot.inside.y), size: spot.size)), at: point)
                }
                // Further in, so that it knows its place before the other asks.
                .onContinuousHover(coordinateSpace: .local) { if case .active(let point) = $0 { spot.inside = point } }
                .onDisappear { tips.leave(id) }
                .accessibilityHint(text)
        } else { content.help(text) }
    }
}

/// The tip of the control under the pointer, above everything else in the window.
struct TipLayer: View {
    var tips = Tips.shared
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        UnderControl(frame: tips.shown?.frame ?? .zero, isAbove: tips.shown?.source != nil) {
            if let source = tips.shown?.source {
                SourceNote(source: source).transition(isStill ? .opacity : .opacity.combined(with: .offset(y: DS.Space.xs)))
            } else if let tip = tips.shown {
                HStack(spacing: DS.Space.s) {
                    Text(tip.words).foregroundStyle(DS.Ink.primary).lineLimit(3)
                    if let key = tip.shortcut { Text(key).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).fixedSize() }
                }
                .font(DS.Font.small).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(DS.Ink.tip, in: RoundedRectangle(DS.Radius.item)).overlay(RoundedRectangle(DS.Radius.item).strokeBorder(DS.Ink.line, lineWidth: 1))
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Centered 8 points below the control, or above it where the window ends. With `isAbove` the other way around.
private struct UnderControl: Layout {
    let frame: CGRect
    var isAbove = false
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let gap = DS.Space.s
        for view in subviews {
            let most = ProposedViewSize(width: min(DS.Size.menuWidth, bounds.width - gap * 2), height: nil), size = view.sizeThatFits(most)
            var y = frame.maxY + gap
            let above = frame.minY - gap - size.height
            if y + size.height > bounds.height - gap || (isAbove && above >= gap) { y = above }
            let x = min(max(frame.midX - size.width / 2, gap), max(bounds.width - gap - size.width, gap))
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + max(y, gap)), proposal: ProposedViewSize(size))
        }
    }
}
