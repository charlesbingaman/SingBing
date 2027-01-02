import AppKit
import Commands
@testable import SingBing
import SwiftUI
import Testing

/// The Settings and Help windows: every page drawn, at rest, with a menu and with the keyboard, and nothing in the Mac's blue.
extension DragTests {
    private func drawn(_ hand: Hand) throws -> NSBitmapImageRep {
        let bitmap = try #require(hand.view.bitmapImageRepForCachingDisplay(in: hand.view.bounds))
        hand.view.cacheDisplay(in: hand.view.bounds, to: bitmap)
        return bitmap
    }
    /// How many points have the blue of the Mac's own selection, buttons and focus rings, light or dark.
    private func blue(in hand: Hand) throws -> Int {
        let bitmap = try drawn(hand)
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else { continue }
                let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
                if b > 0.6, r < b * 0.45, g > b * 0.3, g < b * 0.72 { count += 1 }
            }
        }
        return count
    }
    private func look(_ hand: Hand, _ name: String) throws {
        try hand.picture(name)
        #expect(try blue(in: hand) == 0, "The Mac's blue in \(name)")
    }
    private func press(_ hand: Hand, _ code: UInt16, _ text: String) async throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hand.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        // The app's monitors see only its own line of events.
        Keyboard.shared.see(code)
        if !PopMenu.shared.answer(event) { NSApp.sendEvent(event) }
        try await hand.settle(0.3)
    }
    private func down(_ hand: Hand) async throws { try await press(hand, 125, "\u{F701}") }

    private struct Shown: View {
        @State var pane = SettingsWindow.Pane.general
        let see: (SettingsWindow.Pane) -> Void
        var body: some View { SettingsPanes(pane: $pane).onChange(of: pane, initial: true) { see(pane) } }
    }
    private func deep(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(deep) }

    /// The test itself would be worth nothing if it didn't see the Mac's blue where it is.
    @Test func blueIsSeen() async throws {
        _ = NSApplication.shared
        let hand = Hand(Color(nsColor: .systemBlue), CGSize(width: 100, height: 100))
        defer { hand.close() }
        try await hand.settle(0.2)
        #expect(try blue(in: hand) > 1000)
    }

    @Test func settings() async throws {
        let app = try await AppTests.app(), before = app.settings.choices, queue = app.player.queue
        defer { app.settings.choices = before; app.player.edit { new, _ in new = queue }; app.player.pause(); PopMenu.shared.close(); Keyboard.shared.isUsed = false }
        app.settings.choices = Choices()
        var pane = SettingsWindow.Pane.general
        let size = WindowSize.settings, hand = Hand(Shown { pane = $0 }.environment(app), size)
        defer { hand.close() }
        try await hand.settle(1)
        try look(hand, "settings-general")

        // By the mouse, page by page.
        for (at, one) in SettingsWindow.Pane.allCases.enumerated() {
            try await hand.click(CGPoint(x: 100, y: WindowSize.top + 4 + 22 + Double(at) * 46))
            #expect(pane == one)
            try look(hand, "settings-\(one)")
            // The lower part too, if there is one.
            if let list = deep(hand.view).first(where: { $0.frame.width > 400 }), let all = list.documentView?.frame.height, all > list.bounds.height + 1 {
                list.contentView.scroll(to: CGPoint(x: 0, y: all - list.bounds.height)); list.reflectScrolledClipView(list.contentView)
                try await hand.settle(0.3)
                try look(hand, "settings-\(one)-end")
            }
        }
        // By the arrow keys.
        try await hand.click(CGPoint(x: 100, y: WindowSize.top + 26))
        #expect(!Keyboard.shared.isUsed)
        try await down(hand)
        #expect(pane == .library && Keyboard.shared.isUsed)
        try look(hand, "settings-keyboard")
        try await press(hand, 126, "\u{F700}")
        #expect(pane == .general)

        // A menu opens in this window, takes the arrow keys and chooses.
        let menu = PopMenu.shared
        for x in stride(from: size.width - 60, to: size.width - 160, by: -20) where !menu.isOpen { try await hand.click(CGPoint(x: x, y: 130)) }
        #expect(menu.isOpen && menu.home == .settings)
        #expect(menu.levels.first?.items.first?.isChecked == true)
        try look(hand, "settings-menu")
        let other = Hand(app)
        try await other.settle(0.6)
        try other.picture("settings-menu-elsewhere")
        other.close()
        #expect(menu.isOpen, "Another window neither shows nor closes it")
        // The line between them is passed over.
        for _ in 0..<3 { try await down(hand) }
        #expect(pane == .general, "The arrow keys belong to the menu")
        try await press(hand, 36, "\r")
        #expect(!menu.isOpen && app.settings.choices.start == .playlists)
    }

    @Test func questionInSettings() async throws {
        let app = try await AppTests.app(), before = app.settings.choices
        defer { app.settings.choices = before }
        app.settings.choices.largeRows.toggle()
        let changed = app.settings.choices, hand = Hand(Shown(pane: .advanced) { _ in }.environment(app), WindowSize.settings)
        defer { hand.close() }
        try await hand.settle(1)
        // The last button of the pane, then Cancel, then the button that does it.
        func ask() async throws { for y in stride(from: 300.0, to: 440, by: 20) where try await !isAsked(hand) { try await hand.click(CGPoint(x: 830, y: y)) } }
        try await ask()
        try look(hand, "settings-question")
        try await hand.click(CGPoint(x: 20, y: 700))
        #expect(app.settings.choices == changed, "A click beside it changes nothing")
        try await ask()
        for y in stride(from: 380.0, to: 460, by: 15) where app.settings.choices == changed { try await hand.click(CGPoint(x: 600, y: y)) }
        #expect(app.settings.choices == Choices())
    }
    /// A question darkens the window's corner.
    private func isAsked(_ hand: Hand) async throws -> Bool {
        try await hand.settle(0.3)
        let bitmap = try drawn(hand)
        return (bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB)?.redComponent ?? 1) < 0.075
    }

    @Test func help() async throws {
        let app = try await AppTests.app(), key = "helpTopic", before = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key); Keyboard.shared.isUsed = false }
        UserDefaults.standard.set(Manual.topics[0].id, forKey: key)
        let hand = Hand(HelpWindow().environment(app), CGSize(width: 940, height: 700))
        defer { hand.close() }
        try await hand.settle(1)
        try look(hand, "help")
        for topic in Manual.topics.dropFirst() {
            UserDefaults.standard.set(topic.id, forKey: key)
            try await hand.settle(0.4)
            try look(hand, "help-\(topic.id)")
        }
        UserDefaults.standard.set(HelpWindow.allKeys, forKey: key)
        try await hand.settle(0.8)
        try look(hand, "help-all-keys")
        // Selected text, which the Mac would show in its own color.
        UserDefaults.standard.set(Manual.topics[0].id, forKey: key)
        try await hand.settle(0.5)
        try await hand.pull(from: CGPoint(x: 330, y: 105), to: CGPoint(x: 700, y: 150))
        try look(hand, "help-selected")
        hand.send(.leftMouseUp, CGPoint(x: 700, y: 150))

        try await hand.click(CGPoint(x: 140, y: WindowSize.top + 23))
        let editor = try #require(hand.window.firstResponder as? NSTextView)
        editor.insertText("volume", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await hand.settle(0.5)
        try look(hand, "help-search")
        editor.insertText(" qqq", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await hand.settle(0.5)
        try look(hand, "help-nothing")
        let small = Hand(HelpWindow().environment(app), WindowSize.helpLeast)
        defer { small.close() }
        try await small.settle(1)
        try look(small, "help-small")
    }

    /// Selected text that isn't in a field gets its color from the Mac, which is asked for a gray instead of its blue. The Mac
    /// reads it once, at the start, so here only the wish can be checked, and that it isn't kept for the next start.
    @Test func selectedTextIsGray() {
        let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        SelectedText.takeOwnColor()
        #expect(UserDefaults.standard.string(forKey: "AppleHighlightColor") == "0.34 0.34 0.36 Other")
        #expect(Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?["AppleHighlightColor"] } == nil)
    }

    /// The ring around a button is there for the keyboard only, and it is white.
    @Test func ringOnlyForTheKeyboard() async throws {
        let app = try await AppTests.app()
        defer { Keyboard.shared.isUsed = false; app.isMini = false }
        Keyboard.shared.see(48); #expect(Keyboard.shared.isUsed)
        Keyboard.shared.see(0); #expect(Keyboard.shared.isUsed, "Typing goes on with it")
        Keyboard.shared.see(nil); #expect(!Keyboard.shared.isUsed, "The mouse ends it")
        struct One: View {
            @FocusState var isOn: Bool
            var body: some View {
                Color.gray.frame(width: 100, height: 60).focusRing(AnyShape(RoundedRectangle(DS.Radius.row))).environment(\.hasKeyboard, isOn).focusable().focused($isOn)
                    .padding(40).background(.black).focusEffectDisabled().task { try? await Task.sleep(for: .milliseconds(200)); isOn = true }
            }
        }
        let hand = Hand(One(), CGSize(width: 180, height: 140))
        defer { hand.close() }
        func white() throws -> Int {
            let bitmap = try drawn(hand)
            let scale = bitmap.pixelsWide / 180
            return (36..<144).count { x in (34..<40).contains { y in (bitmap.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB)?.redComponent ?? 0) > 0.8 } }
        }
        try await hand.settle(0.6)
        #expect(try white() == 0 && ButtonFocus.count == 0)
        Keyboard.shared.isUsed = true
        try await hand.settle(0.3)
        #expect(try white() > 50 && ButtonFocus.count == 1)
        try look(hand, "ring")
    }

    /// Nothing is shared before somebody turns it on, and only a look at the numbers and a click lets a phone in.
    @Test func sharingIsOffAndAsks() async throws {
        let app = try await AppTests.app()
        #expect(!Choices().sharesWithPhone && !app.settings.choices.sharesWithPhone && app.phones.state == .off)
        let pane = DragTests.Hand(SettingsPanes(pane: .constant(.library)).environment(app), CGSize(width: WindowSize.settings.width, height: WindowSize.settings.height))
        try await pane.settle(1); try pane.picture("sharing-off"); pane.close()
        let hand = DragTests.Hand(app, CGSize(width: 1500, height: 800))
        defer { app.phones.request = nil; hand.close() }
        app.phones.request = .init(phone: "A phone", digits: "482913")
        try await hand.settle(1); try hand.picture("sharing-asks")
    }
}
