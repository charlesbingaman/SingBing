import AppKit
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// SingBing's own menus, tooltips, sliders, scroll bars and fields, with real events in a view that is on no screen.
/// Beside the drags, because all of them use the one app there is.
extension DragTests {
    @Test func menuPlaces() {
        let window = CGSize(width: 1000, height: 700), size = CGSize(width: 200, height: 300)
        func place(_ x: Double, _ y: Double, _ width: Double = 0, _ height: Double = 0, isBeside: Bool = false) -> CGPoint { PopMenu.place(size, at: CGRect(x: x, y: y, width: width, height: height), isBeside: isBeside, in: window) }
        #expect(place(100, 100) == CGPoint(x: 100, y: 100))
        #expect(place(950, 650) == CGPoint(x: 750, y: 350))
        #expect(place(100, 100, 80, 44) == CGPoint(x: 100, y: 148))
        #expect(place(700, 600, 200, 36, isBeside: true) == CGPoint(x: 498, y: 392))
    }

    @Test func shortcutsInTips() {
        #expect(Tips.split("Search and commands (⌘K)") == ("Search and commands", "⌘K"))
        #expect(Tips.split("Appearance ()") == ("Appearance", nil))
        #expect(Tips.split("Shuffle: Off") == ("Shuffle: Off", nil))
        #expect(Tips.split("Songs (all of them)") == ("Songs (all of them)", nil))
    }

    private func key(_ hand: Hand, _ code: UInt16, _ text: String = "") async throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hand.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        // The app's monitors see only its own line of events.
        if !PopMenu.shared.answer(event) { NSApp.sendEvent(event) }
        try await hand.settle(0.15)
    }
    private func right(_ hand: Hand, _ point: CGPoint) async throws {
        hand.send(.rightMouseDown, point); try await hand.settle(0.05); hand.send(.rightMouseUp, point)
        try await hand.settle(0.3)
    }

    @Test func menuOfASong() async throws {
        let app = try await AppTests.app(), menu = PopMenu.shared
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.perform(.showLibrary)
        app.open(.album(album.id))
        app.play(songs, from: source, at: 0)
        app.player.pause()
        app.player.edit { queue, place in queue.clear(.upNext, position: place) }
        let hand = Hand(app), row = CGPoint(x: 950, y: 452)
        defer { menu.close(); hand.close() }
        try await hand.settle(1)

        // On a busy Mac the page may still be on its way.
        for _ in 0..<10 where !menu.isOpen { try await right(hand, row) }
        #expect(menu.levels.first?.items.first?.title == "Play")
        #expect(menu.levels.first?.anchor.origin == row)
        #expect(app.player.queue.current?.track == songs[0].id, "A right click doesn't play")
        try await key(hand, 125); try await key(hand, 125)
        #expect(menu.levels.first?.lit == 1)
        try hand.picture("own-menu")
        try await key(hand, 36)
        #expect(!menu.isOpen && app.player.queue.upNext.map(\.track) == [songs[4].id])
        app.undo()

        // Letters go to a line, Escape closes, and so does a click beside it, which does nothing else.
        try await right(hand, row)
        // On a busy Mac the menu takes a moment until it answers.
        for _ in 0..<10 where menu.levels.first?.lit == nil { try await key(hand, 5, "g") }
        #expect(menu.levels.first.flatMap { level in level.lit.map { level.items[$0].title } }?.hasPrefix("Go to") == true)
        try await key(hand, 53)
        #expect(!menu.isOpen)
        try await hand.click(row, .control)
        #expect(menu.isOpen && app.player.queue.current?.track == songs[0].id)
        try await hand.click(CGPoint(x: 950, y: 394))
        #expect(!menu.isOpen && app.player.queue.current?.track == songs[0].id)

        // By the mouse, near the corner of the window.
        let corner = CGPoint(x: 1660, y: 705)
        try await right(hand, corner)
        #expect(menu.isOpen)
        try hand.picture("own-menu-corner")
        menu.close()

        // The left click still plays.
        try await hand.settle(0.3)
        try await hand.click(row)
        #expect(app.player.queue.current?.track == songs[4].id)
        app.player.pause()

        try await right(hand, row)
        let play = CGPoint(x: row.x + 60, y: row.y + 6 + 18 + 36)
        hand.send(.mouseMoved, play); try await hand.settle(0.2)
        try await hand.click(play)
        #expect(!menu.isOpen && app.player.queue.upNext.count == 1)
        app.undo()
    }

    @Test func menuBeside() async throws {
        let app = try await AppTests.app(), menu = PopMenu.shared, hand = Hand(app)
        defer { menu.close(); hand.close() }
        try await hand.settle(0.5)
        var done = ""
        menu.open([PopItem("Play", symbol: "play", shortcut: "↩") {}, PopItem("Sleep Timer", symbol: "moon") { PopItem("15 Minutes") { done = "15" }; PopItem("30 Minutes", isChecked: true) { done = "30" } },
                   PopItem("Not now", isDisabled: true) {}, .divider, PopItem("Delete Playlist", symbol: "trash", isDestructive: true) {}], at: CGRect(x: 500, y: 300, width: 0, height: 0), from: UUID())
        try await hand.settle(0.3)
        try await key(hand, 125); try await key(hand, 125); try await key(hand, 124)
        try await hand.settle(0.3)
        #expect(menu.levels.count == 2)
        try await key(hand, 125)
        try hand.picture("own-menu-beside")
        try await key(hand, 36)
        #expect(done == "30" && !menu.isOpen)
    }

    @Test func popUpButton() async throws {
        let app = try await AppTests.app(), menu = PopMenu.shared
        app.perform(.showLibrary); app.open(.section(.songs))
        let hand = Hand(app), old = app.browser.sort
        defer { menu.close(); hand.close(); app.browser.sort = old }
        try await hand.settle(1)
        let all = Array(stride(from: 700.0, to: 1240, by: 20))
        for x in all.reversed() where !menu.isOpen { try await hand.click(CGPoint(x: x, y: 96)) }
        #expect(menu.levels.first?.items.contains { $0.isChecked } == true)
        try hand.picture("own-popup")
    }

    /// A press on the mark opens its note and leaves the song alone.
    @Test func theSourceMarkExplainsItself() {
        var own = Track(path: "a", title: "One"), download = own, stream = Track(path: Track.streamPrefix + "1", title: "Two")
        own.access = .open; download.access = .protected; stream.access = .protected
        #expect(SourceMark(own) == nil && SourceMark(nil) == nil)
        #expect(SourceMark(download)?.source == .download && SourceMark(stream)?.source == .catalog)
        let tips = Tips()
        defer { tips.stop() }
        tips.hold(.download, at: CGRect(x: 10, y: 10, width: 14, height: 14))
        tips.hover(UUID(), .init(words: "Other", shortcut: nil, frame: .zero), at: .zero); tips.leave(UUID())
        #expect(tips.shown?.source == .download, "It stays until a press elsewhere")
    }

    @Test func wordsOfTheSearch() {
        func found(_ title: String, _ words: String) -> [String] { SearchWords.matches(in: title, for: words).map { String(title[$0]) } }
        #expect(found("Harbor Lights at the Harbor", "harb li") == ["Harb", "Harb", "Li"])
        #expect(found("Élan", "ela") == ["Éla"] && found("Sharbor", "harb").isEmpty && found("One", " ").isEmpty)
        let fits: [Int] = ["ninth floor", "nin", "flo", "oor"].map { SearchWords.fit("Ninth Floor", $0) }
        #expect(fits == [3, 2, 1, 0])
    }

    @Test func tipsComeAndGo() async throws {
        let app = try await AppTests.app()
        let hand = Hand(app)
        defer { hand.close() }
        try await hand.settle(0.8)
        // The pointer can't rest in a window that is on no screen, so this asks as a control does.
        let key = CGRect(x: 243, y: 964, width: 128, height: 80), tip = Tips.Tip(words: "Play", shortcut: "Space", frame: key), id = UUID(), tips = Tips.shared
        tips.hover(id, tip, at: CGPoint(x: 300, y: 1000))
        try await hand.settle(0.3)
        #expect(tips.shown == nil)
        tips.hover(id, tip, at: CGPoint(x: 310, y: 1000))
        try await hand.settle(0.4)
        #expect(tips.shown == nil, "Only once the pointer rests")
        try await hand.settle(0.4)
        #expect(tips.shown == tip)
        try hand.picture("own-tip")
        tips.hover(id, tip, at: CGPoint(x: 320, y: 1000))
        try await hand.settle(0.8)
        #expect(tips.shown == nil, "It goes when the pointer moves, and comes again only after it was elsewhere")
        tips.leave(id)
        tips.hover(id, tip, at: CGPoint(x: 320, y: 1000)); try await hand.settle(0.7)
        #expect(tips.shown == tip)
        func escape(_ time: Double) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        }
        #expect(try tips.takesEscape(escape(1)) && tips.shown == nil, "Escape closes the tip")
        #expect(try tips.takesEscape(escape(1)), "and whoever sees the same press later does nothing with it")
        #expect(try !tips.takesEscape(escape(2)), "Without a tip that can be seen, Escape is for something else")
        tips.leave(id)
        #expect(tips.shown == nil)
    }

    @Test func glideSlider() async throws {
        final class Box { var value = 0.5 }
        struct Shown: View {
            let box: Box
            @State var value = 0.5
            var body: some View {
                VStack { GlideSlider(title: "Energy", value: $value, in: 0...1) { ($0 * 4).rounded() / 4 }.onChange(of: value) { box.value = value }; GlideSlider(title: "Off", value: $value, in: 0...1).disabled(true) }
                    .padding(20).frame(width: 400, height: 140).background(.black).allowsWindowActivationEvents(true)
            }
        }
        _ = NSApplication.shared
        let box = Box(), hand = Hand(Shown(box: box), CGSize(width: 400, height: 140))
        defer { hand.close() }
        try await hand.settle(0.4)
        func x(_ part: Double) -> Double { 20 + GlideSlider.inset + part * (360 - 2 * GlideSlider.inset) }
        hand.send(.leftMouseDown, CGPoint(x: x(0.5) + 5, y: 46)); try await hand.settle(0.05)
        for i in 1...10 { hand.send(.leftMouseDragged, CGPoint(x: x(0.5) + 5 + (x(0.8) - x(0.5)) * Double(i) / 10, y: 46)); try await hand.settle(0.02) }
        #expect(abs(box.value - 0.8) < 0.01, "\(box.value)")
        try hand.picture("own-slider")
        hand.send(.leftMouseUp, CGPoint(x: x(0.8) + 5, y: 46)); try await hand.settle(0.3)
        #expect(box.value == 0.75)
    }

    @Test func scrollBar() async throws {
        let app = try await AppTests.app()
        app.perform(.showLibrary); app.open(.section(.songs))
        let hand = Hand(app)
        defer { hand.close() }
        try await hand.settle(1)
        func deep(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(deep) }
        let all = deep(hand.view)
        for list in all where (list.documentView?.frame.height ?? 0) > list.bounds.height + 100 {
            list.contentView.scroll(to: CGPoint(x: 0, y: 300)); list.reflectScrolledClipView(list.contentView)
        }
        try await hand.settle(0.3)
        try hand.picture("own-bar")
        // The thumb can be pulled: a tenth of the way is a tenth of the list.
        let list = try #require(all.first { ($0.documentView?.frame.height ?? 0) > $0.bounds.height + 100 && $0.frame.width > 500 })
        #expect(!list.hasVerticalScroller)
        let old = list.contentView.bounds.minY, box = list.convert(list.bounds, to: nil), thumb = CGPoint(x: box.maxX - 4, y: 1080 - box.maxY + 80)
        try await hand.pull(from: thumb, to: CGPoint(x: thumb.x, y: thumb.y + 200))
        #expect(list.contentView.bounds.minY > old + 500, "\(old) \(list.contentView.bounds.minY)")
        try hand.picture("own-bar-held")
        try await hand.drop()
    }

    @Test func fields() async throws {
        let app = try await AppTests.app()
        let hand = Hand(app)
        defer { app.panel = nil; hand.close() }
        app.panel = .newPlaylist([])
        try await hand.settle(1)
        let editor = try #require(hand.window.firstResponder as? NSTextView)
        editor.insertText("Evening Walk", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await hand.settle(0.3)
        editor.selectAll(nil)
        try await hand.settle(0.3)
        #expect((editor.selectedTextAttributes[.backgroundColor] as? NSColor)?.usingColorSpace(.sRGB).map { abs($0.alphaComponent - 0.28) < 0.01 && $0.redComponent > 0.99 } == true)
        try hand.picture("own-field")
        app.panel = .search
        try await hand.settle(1)
        (hand.window.firstResponder as? NSTextView)?.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await hand.settle(0.6)
        try hand.picture("own-search")
    }
}
