import AppKit
import Foundation
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// Where the rows of a list lie while songs are dragged.
@Suite struct RowLayoutTests {
    private func layout(_ count: Int = 5, fixed: Int = 0, lifted: Set<Int> = [], gap: Int? = nil, coming: Int = 0) -> RowLayout<Int> {
        RowLayout(rows: (0..<count).map { .init(id: $0, height: 10) }, fixed: fixed, lifted: lifted, gap: gap, gapHeight: 10, coming: coming)
    }
    @Test func theOthersMakeRoom() {
        // The second song on its way below the fourth.
        let places = layout(lifted: [1], gap: 3, coming: 1).places()
        #expect(places.tops == [0: 0, 2: 10, 3: 20, 4: 40])
        #expect(places.gapTop == 30)
        #expect(places.numbers == [0: 1, 2: 2, 3: 3, 4: 5])
        #expect(places.gapNumber == 4)
        #expect(places.height == 50)
    }
    @Test func severalCloseUp() {
        let places = layout(lifted: [0, 2, 4], gap: 2, coming: 3).places()
        #expect(places.tops == [1: 0, 3: 10])
        #expect(places.gapTop == 20 && places.height == 30)
    }
    @Test func theGapFollowsTheMiddle() {
        let list = layout(lifted: [1], gap: 1, coming: 1)
        #expect(list.gap(near: 5) == 0)
        #expect(list.gap(near: 9) == 0)
        #expect(list.gap(near: 11) == 1)
        #expect(list.gap(near: 400) == 4)
        #expect(list.gap(near: -400) == 0)
        #expect(list.home(of: 1) == 1)
    }
    @Test func nothingOpensAboveTheOrder() {
        let list = layout(fixed: 2, lifted: [3], gap: 2, coming: 1)
        #expect(list.gap(near: -50) == 2)
        #expect(list.places().numbers == [2: 2, 4: 3])
    }
}

/// Real mouse events in a real view that is on no screen.
typealias DragTests = OneApp.DragTests
extension OneApp {
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct DragTests {
    /// Without this the first click would only bring the window to the front.
    final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true }; override var canBecomeKey: Bool { true } }
    @MainActor final class Hand {
        /// In the middle of the strip at the bottom, which takes no songs, in the window of the usual size.
        static let onStrip = CGPoint(x: 700, y: 1080 - DS.Size.stripRoom - DS.Size.strip / 2)
        let window: NSWindow, view: NSView
        private var at = CGPoint.zero
        convenience init(_ app: AppModel, _ size: CGSize = CGSize(width: 1728, height: 1080)) { self.init(RootView().environment(app), size) }
        init(_ root: some View, _ size: CGSize) {
            window = KeyWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            // On no screen the Mac's own animation for a window never ends, and each keeps a thread until there are none left.
            window.animationBehavior = .none
            window.appearance = NSAppearance(named: .darkAqua)
            view = NSHostingView(rootView: root.preferredColorScheme(.dark))
            view.frame = CGRect(origin: .zero, size: size)
            window.contentView = view
            // Far from every screen, see-through and never in front: only so that the Mac gives it its events.
            (window.alphaValue, window.ignoresMouseEvents) = (0, true)
            window.setFrameOrigin(CGPoint(x: -30000, y: -30000))
            window.orderBack(nil)
        }
        func settle(_ seconds: Double = 0.5) async throws {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end { view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(15)) }
        }
        func send(_ type: NSEvent.EventType, _ point: CGPoint, _ keys: NSEvent.ModifierFlags = []) {
            at = point
            let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: view.bounds.height - point.y), modifierFlags: keys, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            HeldKeys.forTests = keys
            PopMenu.shared.eventForTests = event
            defer { PopMenu.shared.eventForTests = nil }
            // Not through the app's line of events: reading it there can end the test run.
            if let event { NSApp.sendEvent(event) }
        }
        func pull(from: CGPoint, to: CGPoint) async throws {
            send(.leftMouseDown, from)
            try await settle(0.05)
            for i in 1...20 { let t = Double(i) / 20; send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); try await settle(0.02) }
            try await settle(0.4)
        }
        func drop() async throws { send(.leftMouseUp, at); try await settle(1) }
        func click(_ point: CGPoint, _ keys: NSEvent.ModifierFlags = []) async throws { send(.leftMouseDown, point, keys); try await settle(0.05); send(.leftMouseUp, point, keys); try await settle(0.4) }
        func picture(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"], let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: name + ".png"))
        }
        func close() { window.contentView = nil; window.orderOut(nil) }
    }

    /// The middle of the nth song in the queue's list, while Up next is empty.
    private func row(_ n: Int, _ list: CGRect, empty: Bool = true) -> CGPoint { CGPoint(x: list.midX, y: list.minY + 44 + (empty ? 38 : 0) + 44 + 68 * (Double(n) + 0.5)) }
    private func queueFrame() throws -> CGRect { try #require(Carry.shared.spots.values.map(\.frame).filter { $0.minX > 1100 && $0.height > 200 }.min { $0.height < $1.height }) }

    @Test func queue() async throws {
        let app = try await AppTests.app()
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.open(.album(album.id))
        app.play(songs, from: source, at: 0)
        app.player.pause()
        app.player.edit { queue, place in queue.clear(.upNext, position: place) }
        let hand = Hand(app)
        defer { hand.close() }
        try await hand.settle(1)
        let list = try queueFrame()
        // A click on a song of the album plays it, and one in the queue goes there.
        try await hand.click(CGPoint(x: 950, y: 452))
        #expect(app.player.queue.current?.track == songs[4].id)
        app.play(songs, from: source, at: 0)
        app.player.pause()
        try await hand.settle()
        try await hand.click(row(1, list))
        #expect(app.player.queue.current?.track == songs[2].id)
        app.play(songs, from: source, at: 0)
        app.player.pause()
        try await hand.settle()

        let old = app.player.queue.rest.map(\.id)
        // Down by two: the others close up and a gap opens, before anything is dropped.
        try await hand.pull(from: row(1, list), to: row(3, list))
        try hand.picture("drag-queue")
        #expect(app.player.queue.rest.map(\.id) == old)
        try await hand.drop()
        var new = old; new.insert(new.remove(at: 1), at: 3)
        #expect(app.player.queue.rest.map(\.id) == new)
        try hand.picture("drag-queue-after")
        app.undo()
        try await hand.settle()
        #expect(app.player.queue.rest.map(\.id) == old)

        // Into Up next.
        try await hand.pull(from: row(2, list), to: CGPoint(x: list.midX, y: list.minY + 50))
        try hand.picture("drag-upnext")
        try await hand.drop()
        #expect(app.player.queue.upNext.map(\.id) == [old[2]])
        app.undo()
        try await hand.settle()

        // Two selected ones together.
        try await hand.click(row(0, list), .command)
        try await hand.click(row(2, list), .command)
        try hand.picture("selected-queue")
        try await hand.pull(from: row(0, list), to: row(4, list))
        try hand.picture("drag-two")
        try await hand.drop()
        #expect(Array(app.player.queue.rest.map(\.id).prefix(2)) == [old[1], old[3]])
        app.undo()
        try await hand.settle()

        // From the album into the queue, a song and then a whole album by its cover.
        let song = CGPoint(x: 900, y: 397), tile = CGPoint(x: 380, y: 704)
        try await hand.pull(from: song, to: row(1, list))
        try hand.picture("drag-album")
        try await hand.drop()
        #expect(app.player.queue.rest.count == old.count + 1)
        #expect(app.player.queue.rest.dropFirst(1).first?.track == songs[3].id || app.player.queue.rest.dropFirst(2).first?.track == songs[3].id)
        #expect(app.browser.place == .album(album.id), "Dropping a song doesn't open anything")
        try hand.picture("drag-album-after")
        app.undo()
        try await hand.settle()
        try await hand.pull(from: tile, to: CGPoint(x: list.midX, y: list.minY + 80))
        try hand.picture("drag-cover")
        try await hand.drop()
        #expect(!app.player.queue.upNext.isEmpty)
        #expect(app.browser.place == .album(album.id), "Dropping a cover doesn't open its album")
        app.undo()
        try await hand.settle()

        // Dropped where nothing takes it, it flies back.
        try await hand.pull(from: song, to: Hand.onStrip)
        try hand.picture("drag-nowhere")
        try await hand.drop()
        #expect(app.player.queue.rest.map(\.id) == old && app.player.queue.upNext.isEmpty)
        #expect(Carry.shared.item == nil)
        // Out of the list, a song of the queue goes back to its place.
        try await hand.pull(from: row(1, list), to: Hand.onStrip)
        try hand.picture("drag-queue-out")
        try await hand.drop()
        #expect(app.player.queue.rest.map(\.id) == old)
        // In the gap around the page it is taken out, and comes back with undo.
        let page = Carry.shared.page
        try await hand.pull(from: row(1, list), to: CGPoint(x: list.midX, y: page.maxY + 7))
        try hand.picture("drag-remove")
        try await hand.drop()
        #expect(app.player.queue.rest.map(\.id) == old.filter { $0 != old[1] })
        try hand.picture("drag-remove-after")
        app.undo()
        #expect(app.player.queue.rest.map(\.id) == old)
        // A hidden queue opens for a song that rests at the edge.
        // Not with the command: without a main window that would only bring the window back.
        app.settings.choices.queueShown[app.page] = false
        try await hand.settle()
        #expect(!app.queueIsShown)
        try await hand.pull(from: song, to: CGPoint(x: page.maxX - 10, y: 500))
        try await hand.settle(0.6)
        try hand.picture("drag-opens-queue")
        #expect(app.queueIsShown)
        hand.send(.leftMouseDragged, Hand.onStrip)
        try await hand.drop()
        app.settings.choices.queueShown[app.page] = true
    }

    @Test func playlist() async throws {
        let app = try await AppTests.app()
        let songs = Array(try await app.library.tracks(sort: .title).prefix(9))
        let list = try await app.library.createPlaylist(named: "Night drive", with: songs.map(\.id))
        try await AppTests.until("the playlist") { app.browser.playlists.contains { $0.id == list.id } }
        app.play(songs, from: QueueSource(kind: .songs, name: "Songs"), at: 1)
        app.player.pause()
        app.perform(.showPlaylists)
        app.open(.playlist(list.id))
        func order() async throws -> [TrackID] { try await app.library.entries(of: list.id).map(\.track.id) }
        let old = try await order()
        let hand = Hand(app)
        defer { hand.close() }
        try await hand.settle(1)
        let queueLeft = try queueFrame().minX
        let frames: [CGRect] = Carry.shared.spots.values.map(\.frame)
        let lists = frames.filter { $0.minX > 250 && $0.maxX < (queueLeft) && $0.height > 200 && $0.width > 400 }
        let box: CGRect = try #require(lists.min { $0.height < $1.height }, "\(frames)")
        func row(_ n: Int) -> CGPoint { CGPoint(x: Double(box.midX), y: Double(box.minY) + 68 * (Double(n) + 0.5)) }
        try await hand.pull(from: row(3), to: row(0))
        try hand.picture("drag-playlist")
        try await hand.drop()
        var new = old; new.insert(new.remove(at: 3), at: 0)
        #expect(try await order() == new)
        try hand.picture("drag-playlist-after")
        app.undo()
        try await hand.settle()
        #expect(try await order() == old)

        // And from the playlist into the queue.
        let queue = try queueFrame(), count = app.player.queue.rest.count
        try await hand.pull(from: row(3), to: CGPoint(x: queue.midX, y: queue.minY + 44 + 38 + 44 + 68 * 1.5))
        try hand.picture("drag-playlist-queue")
        try await hand.drop()
        #expect(app.player.queue.rest.count == count + 1)
        #expect(try await order() == old)
        app.perform(.showLibrary)
    }
}
}
