import AppKit
import Commands
@testable import SingBing
import SwiftUI
import Testing

/// Where Tab goes in the real window: to every control once, one part of the window after the other, and back.
extension DragTests {
    private struct Spot { let name: String, role: String, box: CGRect, isEnabled: Bool }
    private enum Part: Int { case top, side, page, queue, menu, strip }

    /// What VoiceOver and the window checks on GitHub's Mac are told about an element. SwiftUI's own elements have no public type.
    private func spot(_ one: Any?, _ hand: Hand) -> Spot? {
        guard let one = one as AnyObject?, let frame = one.accessibilityFrame?() else { return nil }
        let box = hand.window.convertFromScreen(frame)
        return Spot(name: (one.accessibilityLabel?() ?? nil) ?? "", role: (one.accessibilityRole?() ?? nil)?.rawValue ?? "", box: CGRect(x: box.minX, y: hand.view.bounds.height - box.maxY, width: box.width, height: box.height), isEnabled: one.isAccessibilityEnabled?() ?? false)
    }
    private func spots(below one: Any, _ hand: Hand, depth: Int = 0) -> [Spot] {
        let inner = depth < 60 ? ((one as AnyObject).accessibilityChildren?() ?? nil) ?? [] : []
        return (spot(one, hand).map { [$0] } ?? []) + inner.flatMap { spots(below: $0, hand, depth: depth + 1) }
    }
    /// What has the keyboard, in the window's own points.
    private func keyed(_ hand: Hand) -> CGRect? {
        guard let view = hand.window.firstResponder as? NSView, view !== hand.view else { return nil }
        let box = view.convert(view.bounds, to: nil)
        return CGRect(x: box.minX, y: hand.view.bounds.height - box.maxY, width: box.width, height: box.height)
    }
    private func isSame(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.midX - b.midX) < 5 && abs(a.midY - b.midY) < 5 }

    /// What Tab does in a window. A made-up key event isn't taken for Tab here, not even by three plain buttons.
    private func tab(_ hand: Hand, back: Bool = false) async throws {
        Keyboard.shared.see(48)
        if back { hand.window.selectPreviousKeyView(nil) } else { hand.window.selectNextKeyView(nil) }
        try await hand.settle(0.05)
    }

    /// Goes around once and a little more, and back again.
    private func goAround(_ name: String, _ app: AppModel) async throws {
        let hand = Hand(app, CGSize(width: 1880, height: 1030))
        defer { hand.close() }
        hand.window.makeKey()
        // As if VoiceOver were on: only then SwiftUI tells what has the keyboard.
        let tell = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApp.responds(to: tell) { NSApp.perform(tell, with: true, with: "AXEnhancedUserInterface") }
        try await hand.settle(1.5)
        let there = spots(below: hand.view, hand)
        if app.panel == nil {
            // What was hidden behind a panel has to be told of again.
            app.perform(.commandSearch); try await hand.settle(0.5)
            #expect(!spots(below: hand.view, hand).contains { $0.name == "Previous" }, "\(name): the page is hidden behind the search")
            app.closePanel(); try await hand.settle(0.6)
        }
        var way: [(name: String, box: CGRect)] = []
        for _ in 0..<160 {
            try await tab(hand)
            let box = try #require(keyed(hand), "\(name): something has the keyboard after \(way.last?.name ?? "the start")")
            if let first = way.first, isSame(first.box, box) { break }
            guard !way.contains(where: { isSame($0.box, box) }) else { Issue.record("\(name): Tab goes in a circle after \(way.last?.name ?? "")"); return }
            let told = try #require(spot(hand.window.accessibilityFocusedUIElement, hand))
            #expect(isSame(told.box, box), "\(name): VoiceOver is told of \(told.role) \(told.name) \(told.box) instead of \(box)")
            #expect(ButtonFocus.count == 1 || ListFocus.shared.isOn || SliderFocus.isOn, "\(name): \(told.name) has a ring")
            way.append((told.name, box))
        }
        #expect(way.count < 160, "\(name): Tab comes around")
        // Songs in lists are for the arrow keys, and the volume and the progress have keys of their own.
        let controls = there.filter { one in
            ["AXButton", "AXCheckBox"].contains(one.role) && one.isEnabled && one.name != "Volume" && !([52, 66].contains(one.box.height) && one.name.contains(", ")) && one.box.minY < 850
        }
        #expect(controls.count > 15)
        // The arrow keys choose a line of the lyrics, too.
        let lyrics = way.first { $0.name == "Lyrics" && $0.box.height > 100 }?.box ?? .null
        // Some can be touched farther above them than below, so the two places aren't quite the same.
        for one in controls where lyrics.isNull || abs(one.box.minX - lyrics.minX) > 5 || abs(one.box.width - lyrics.width) > 5 { #expect(way.contains { isSame($0.box, one.box) || one.box.insetBy(dx: -4, dy: -4).contains($0.box) }, "\(name): Tab gets to \(one.name) \(one.box)") }

        let menu = hand.view.bounds.width - app.menuWidth, queue = way.first { $0.name.isEmpty }?.box.minX ?? .infinity
        func part(_ box: CGRect) -> Part {
            // The menu goes on below the window's edge, but nothing in it is as tall as the keys of the strip there.
            if box.minY > 890, box.height >= 60 { return .strip }
            if app.menuIsOpen, box.minX >= menu { return .menu }
            if box.maxY < 90 { return .top }
            if box.minX >= queue - 10 { return .queue }
            return box.maxX < 270 && app.page != .nowPlaying ? .side : .page
        }
        // It may have begun within the top bar, so the way is turned to where the bar begins.
        let parts = way.map { part($0.box).rawValue }, start = try #require(parts.indices.first { parts[$0] == 0 && parts[$0 == 0 ? parts.count - 1 : $0 - 1] != 0 })
        let turned = Array(parts[start...] + parts[..<start])
        #expect(turned == turned.sorted(), "\(name): one part after the other, and not \(zip(way.map(\.name), parts).map { "\($0) \($1)" })")

        // It stands on the first one again.
        for one in way.reversed() {
            try await tab(hand, back: true)
            #expect(keyed(hand).map { isSame($0, one.box) } == true, "\(name): Shift and Tab go back to \(one.name)")
        }
    }

    @Test(.timeLimit(.minutes(3))) func tabGoesAround() async throws {
        let app = try await AppTests.app(), choices = app.settings.choices
        guard FullTabbing.turnOn() else { print("Keyboard navigation is off on this Mac and can't be turned on for the test"); return }
        defer { FullTabbing.restore(); app.panel = nil; app.settings.choices = choices; app.perform(.showLibrary); Keyboard.shared.isUsed = false }
        let album = try #require(try await app.library.albums(sort: .artist).first { $0.trackCount > 5 })
        let (songs, source) = try #require(await app.songs(in: .album(album.id)))
        app.perform(.showLibrary); app.open(.section(.albums)); app.open(.album(album.id))
        app.play(songs, from: source, at: 0); app.player.pause()
        if !app.queueIsShown { app.perform(.toggleQueue) }
        try await goAround("album", app)
        app.perform(.toggleAppearance)
        try await goAround("customization", app)
        app.panel = nil
        app.perform(.showNowPlaying)
        try await goAround("now playing", app)
    }
}

/// Keyboard navigation in System Settings, which lets Tab get to buttons, for this process only. AppKit and SwiftUI ask
/// a function of the system that remembers the setting, so what it remembers is changed, and nothing on the Mac.
@MainActor private enum FullTabbing {
    private static var changed: UnsafeMutablePointer<UInt8>?
    static func restore() { changed?.pointee &= ~2; changed = nil }
    static func turnOn() -> Bool {
        if NSApplication.shared.isFullKeyboardAccessEnabled { return true }
        guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_IsFullTabbingEnabled") else { return false }
        let start = UInt(bitPattern: found) & 0x7F_FFFF_FFFF
        func word(_ n: Int) -> UInt32 { UnsafePointer<UInt32>(bitPattern: start + UInt(n * 4))!.pointee }
        // adrp x8, ldrb w8, and the second bit of it is the answer.
        guard let end = (2..<100).first(where: { word($0) == 0x5301_0500 }), word(end - 2) & 0x9F00_001F == 0x9000_0008, word(end - 1) & 0xFFC0_03FF == 0x3940_0108 else { return false }
        let far = word(end - 2), pages = Int(Int32(bitPattern: ((far >> 5 & 0x7FFFF) << 2 | far >> 29 & 3) << 11) >> 11)
        let page = UInt(Int((start + UInt((end - 2) * 4)) & ~0xFFF) + (pages << 12))
        changed = UnsafeMutablePointer(bitPattern: page + UInt(word(end - 1) >> 10 & 0xFFF))
        changed?.pointee |= 2
        return NSApp.isFullKeyboardAccessEnabled
    }
}
