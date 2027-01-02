import AppKit
import Commands
import SwiftUI

/// A way of being with the playing song. It stands in place of the page, over the place that it was opened from, and
/// leads back there. It is no place itself: it has no entry in the top bar and none in the way back.
enum SongView: String, CaseIterable {
    case equalizer, karaoke, inside

    var title: String { switch self { case .equalizer: "EQ"; case .karaoke: "Karaoke"; case .inside: "Inside the Song" } }
    var command: AppCommand { switch self { case .equalizer: .equalizer; case .karaoke: .karaoke; case .inside: .insideTheSong } }
    /// In full screen the top bar and the head go out after a while, because this is looked at from across the room.
    var hidesHead: Bool { switch self { case .equalizer: false; case .karaoke, .inside: true } }
    /// Karaoke and Inside the Song stand on the same black stage, which stays when one leads to the other.
    var isOnStage: Bool { self != .equalizer }
}

extension AppModel {
    /// Apple gives no sound data for its songs, so those can't be taken apart.
    var canGoInside: Bool { player.current.map { $0.access == .open && !$0.isStream } ?? false }
    func toggleInside() {
        if songView != .inside, player.current != nil, !canGoInside { return say("Apple Music songs can't be opened. Songs on this Mac can.") }
        toggle(.inside)
    }
    var stageIsOpen: Bool { songView?.isOnStage == true }
    var equalizerIsOpen: Bool { songView == .equalizer }
    /// The button or the key that opens it closes it too. From one to another goes straight, and back goes to the place.
    func toggle(_ view: SongView) { withAnimation(DS.Motion.calm()) { songView = songView == view ? nil : view } }
    func leaveSongView() { withAnimation(DS.Motion.calm()) { songView = nil } }
    /// A song view that was opened from the full-screen visualizer leads back to it.
    var showsOnlyVisualizer: Bool { visualizerIsFull && songView == nil }
    /// Nothing but the song is left to see.
    var headIsHidden: Bool { isFullScreen && panel == nil && stillness.isStill && songView?.hidesHead == true }
}

/// Whether nobody has touched or moved anything for four seconds. It watches only while a song view asks it to.
@MainActor @Observable final class Stillness {
    private(set) var isStill = false
    /// One song view's watch ends after the next one's has begun, so what they share is put back by the last.
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var heardBefore: Bool?
    @ObservationIgnored private var last = ContinuousClock.now
    @ObservationIgnored private var wait: Task<Void, Never>?

    /// Until the task that calls it is cancelled.
    func watch(_ window: NSWindow?) async {
        if watchers == 0 { heardBefore = window?.acceptsMouseMovedEvents }
        watchers += 1
        window?.acceptsMouseMovedEvents = true
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .scrollWheel, .keyDown, .directTouch]) { [weak self] event in
            MainActor.assumeIsolated { self?.moved() }
            return event
        }
        moved()
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        monitor.map(NSEvent.removeMonitor)
        watchers -= 1
        guard watchers == 0 else { return }
        wait?.cancel()
        isStill = false
        if let heard = heardBefore { window?.acceptsMouseMovedEvents = heard }
    }
    /// One task waits for all of the movements, and not a new one for each.
    func moved() {
        last = .now
        if isStill { isStill = false }
        guard wait == nil else { return }
        wait = Task { [weak self] in
            while let self, !Task.isCancelled {
                let end = self.last + .seconds(DS.Motion.stillAfter)
                if end <= .now { self.isStill = true; break }
                try? await Task.sleep(until: end)
            }
            self?.wait = nil
        }
    }
}

/// Two fingers to the right leave a song view, as they go back elsewhere on the Mac. What moves sideways itself keeps them.
@MainActor enum BackSwipe {
    private static var way = CGSize.zero, isMeant = false
    /// True if the event was the last that was needed.
    static func took(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.momentumPhase.isEmpty, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return false }
        if event.phase == .began { (way, isMeant) = (.zero, !movesSideways(at: event, in: window)) }
        guard isMeant, !event.phase.isEmpty else { return false }
        let turn: Double = event.isDirectionInvertedFromDevice ? 1 : -1
        way.width += event.scrollingDeltaX * turn
        way.height += abs(event.scrollingDeltaY)
        guard event.phase == .changed, way.width > 90, way.width > 3 * way.height else { return false }
        isMeant = false
        return true
    }
    private static func movesSideways(at event: NSEvent, in window: NSWindow) -> Bool {
        guard let content = window.contentView, let root = content.superview else { return false }
        var view = content.hitTest(root.convert(event.locationInWindow, from: nil))
        while let one = view {
            if one is TakesSwipes { return true }
            if let scroll = one as? NSScrollView, let size = scroll.documentView?.frame.width, size > scroll.contentSize.width + 1 { return true }
            view = one.superview
        }
        return false
    }
}
/// A view for which a swipe to the side means something of its own.
@MainActor protocol TakesSwipes {}
