import Foundation
import Testing
@testable import Commands

private let playing: CommandContext = {
    var c = CommandContext()
    (c.isPlaying, c.hasSong, c.hasAlbum, c.upNextCount, c.canUndo, c.canRedo) = (true, true, true, 3, true, true)
    return c
}()
private let search = CommandSearch(context: playing)
private func first(_ text: String) -> TypedCommand? { search.results(for: text).first?.action }

@Suite struct CommandList {
    @Test func everyCommandHasItsWords() {
        for command in AppCommand.allCases {
            #expect(!command.title.isEmpty && !command.searchWords.isEmpty)
            #expect(command.explanation.hasSuffix("."), "\(command)")
        }
        #expect(Set(AppCommand.allCases.map(\.title)).count == AppCommand.allCases.count)
        #expect(Set(AppCommand.allCases.map(\.menu)) == Set(CommandMenu.allCases))
    }

    @Test func keysAreUniqueAndLeaveTheMacsOwnAlone() {
        let keys = AppCommand.allCases.compactMap(\.defaultKey)
        #expect(Set(keys).count == keys.count)
        let system: [KeyPress] = [
            .init("q", .command), .init("w", .command), .init("h", .command), .init("m", .command), .init("h", [.command, .option]),
            .init("m", [.command, .option]), .init("f", [.command, .control]), .init("d", [.command, .option]), .init("q", [.command, .control]),
            .init("3", [.command, .shift]), .init("4", [.command, .shift]), .init("5", [.command, .shift]), .init("q", [.command, .shift]),
            .init("a", .command), .init("c", .command), .init("v", .command), .init("x", .command), .init(.space, .command), .init(.space, [.command, .control]),
        ]
        // Full screen has the key that the Mac gives it. Nothing else may take it.
        let others = AppCommand.allCases.filter { $0 != .fullScreen }.compactMap(\.defaultKey)
        #expect(Set(others).isDisjoint(with: system))
    }

    @Test func keysReadAsInMenus() {
        #expect(KeyPress("Z", [.shift, .command]).symbol == "⇧⌘Z")
        #expect(KeyPress(.left, [.command, .control, .option]).symbol == "⌃⌥⌘←")
        #expect(KeyPress(.space).yieldsToTyping && KeyPress("z", .command).yieldsToTyping && KeyPress(.left, .command).yieldsToTyping)
        #expect(!KeyPress("k", .command).yieldsToTyping && !KeyPress("a", [.command, .option]).yieldsToTyping)
    }

    @Test func keysCanBeStored() throws {
        let keys = AppCommand.allCases.compactMap(\.defaultKey)
        #expect(try JSONDecoder().decode([KeyPress].self, from: JSONEncoder().encode(keys)) == keys)
    }

    @Test func contextDecidesWhatIsPossible() {
        let quiet = CommandContext()
        #expect(!quiet.isAvailable(.next) && !quiet.isAvailable(.undoQueue) && !quiet.isAvailable(.sleepOff) && quiet.isAvailable(.settings))
        #expect(playing.isAvailable(.next) && playing.title(of: .playPause) == "Pause" && quiet.title(of: .playPause) == "Play")
    }

    @Test func whatDoesNothingIsNotAvailable() {
        var c = CommandContext()
        c.hasFolder = true
        #expect(c.isAvailable(.playPause) && c.isAvailable(.rescan) && !c.isAvailable(.goBack) && !c.isAvailable(.goForward))
        (c.hasPlayable, c.isLooking, c.canGoBack) = (false, true, true)
        #expect(!c.isAvailable(.playPause) && !c.isAvailable(.rescan) && c.isAvailable(.goBack))
        // A song that isn't in the library: it plays, but leads nowhere.
        c.hasSong = true
        #expect(c.isAvailable(.playPause) && !c.isAvailable(.goToAlbum) && !c.isAvailable(.goToArtist) && !c.isAvailable(.playAlbumAgain))
        (c.canTurnUp, c.hasAppleMusic) = (false, false)
        #expect(!c.isAvailable(.volumeUp) && c.isAvailable(.volumeDown) && !c.isAvailable(.showAppleMusicOnly))
        c.active = [.showAppleMusicOnly]
        #expect(c.isAvailable(.showAppleMusicOnly), "The chosen one can be seen")
        // A timer of 45 minutes marks none of the three, and can be switched off.
        #expect(!c.isAvailable(.sleepOff))
        c.hasSleepTimer = true
        #expect(c.isAvailable(.sleepOff))
    }

    @Test func undoSaysWhat() {
        var c = CommandContext()
        #expect(c.title(of: .undoQueue) == "Undo" && c.title(of: .redoQueue) == "Redo")
        (c.canUndo, c.canRedo, c.undoName, c.redoName) = (true, true, "Move 3 Songs", "Top Strip")
        #expect(c.title(of: .undoQueue) == "Undo Move 3 Songs" && c.title(of: .redoQueue) == "Redo Top Strip")
    }
}

@Suite struct Typed {
    @Test(arguments: [
        ("volume 40", TypedCommand.volume(40)), ("voice 30", .voice(30)), ("voice to 30%", .voice(30)), ("singer off", .voice(0)), ("voice 400", .voice(100)), ("Vol 40%", .volume(40)), ("set volume to 400", .volume(100)), ("volume 0", .volume(0)),
        ("sleep 30", .sleep(minutes: 30)), ("sleep in 20 min", .sleep(minutes: 20)), ("sleep 45min", .sleep(minutes: 45)),
        ("sleep in 2 hours", .sleep(minutes: 120)), ("sleep 1:30", .sleep(minutes: 90)), ("sleep in an hour", .sleep(minutes: 60)),
        ("skip to 1:30", .skip(to: 90)), ("go to 1:02:03", .skip(to: 3723)), ("jump to 45", .skip(to: 45)), ("skip to 2 min", .skip(to: 120)),
        ("play Kind of Blue", .play("Kind of Blue")), ("play  Beyoncé", .play("Beyoncé")), ("play next So What", .playNext("So What")),
        ("queue So What", .queue("So What")), ("add So What to queue", .queue("So What")), ("add So What to up next", .playNext("So What")), ("shuffle Nina Simone", .shuffle("Nina Simone")),
        ("go to Nina Simone", .goTo("Nina Simone")), ("go to 1999", .goTo("1999")), ("output AirPods Pro", .output("AirPods Pro")),
        ("output to Kitchen", .output("Kitchen")), ("search for volume 40", .search("volume 40")),
    ]) func verbs(text: String, wanted: TypedCommand) { #expect(first(text) == wanted) }

    @Test(arguments: [
        ("play the album again", AppCommand.playAlbumAgain), ("play pause", .playPause), ("pause", .playPause), ("play", .playPause), ("play next", .next),
        ("shuffle albums", .shuffleAlbums), ("shuffle off", .shuffleOff), ("go to album", .goToAlbum), ("go to library", .showLibrary),
        ("go to settings", .settings), ("sleep timer off", .sleepOff), ("volume up", .volumeUp), ("queue", .toggleQueue), ("mute", .mute),
    ]) func commandsBeatNames(text: String, wanted: AppCommand) { #expect(first(text) == .app(wanted)) }

    @Test(arguments: ["volume loud", "volume -5", "volume 1e9", "volume 99999999999999999999", "sleep well", "sleep 0", "sleep 99999", "skip to 1:75", "skip to :", "volume", "play", "1:30"])
    func nonsenseIsNoCommand(text: String) { #expect(TypedCommand.readings(of: text).isEmpty) }

    @Test func aTitleThatBeginsWithNextIsOfferedToo() {
        #expect(TypedCommand.readings(of: "play next to me") == [.playNext("to me"), .play("next to me")])
    }
}

@Suite struct Finding {
    @Test(arguments: [
        (">setings", AppCommand.settings), (">shufle songs", .shuffleSongs), (">songs shuffle", .shuffleSongs), (">visualiser halftone", .visualizerHalftone),
        (">viz rib", .visualizerRibbons), (">left strip", .stripLeft), (">louder", .volumeUp), (">preferences", .settings), (">fullscreen", .fullScreen), (">fullscreen viz", .fullScreenVisualizer),
        (">loop", .repeatAll), (">paly", .playPause), (">keys", .allShortcuts), (">vivid", .presetVivid), (">clear queue", .clearUpNext),
    ]) func findsCommands(text: String, wanted: AppCommand) {
        let found = search.results(for: text).prefix(3).map(\.action)
        #expect(found.contains(.app(wanted)), "\(found)")
    }

    @Test func plainTextSearchesTheLibrary() {
        #expect(first("Nina Simone") == .search("Nina Simone"))
        for word in ["blue", "love", "night", "heart"] { #expect(first(word) == .search(word)) }
        #expect(first("美空ひばり") == .search("美空ひばり"))
        // A word without meaning for a command, such as the beginning of a band's name, brings none.
        #expect(search.results(for: "the").map(\.action) == [.search("the")])
        // Any plain text can still be looked up, also when a command comes first.
        #expect(search.results(for: "mute").contains { $0.action == .search("mute") })
    }

    @Test func theSignLeavesOnlyCommands() {
        for text in [">", "> play blue", ">sleep 30", ">volume"] {
            #expect(search.results(for: text).allSatisfy { if case .app = $0.action { true } else { false } })
        }
        #expect(search.results(for: ">").count > 40)
        #expect(search.results(for: ">xyzzyq").isEmpty)
    }

    @Test func emptyTextSuggests() {
        #expect(search.results(for: "  ").first?.title == "Pause")
        var fresh = CommandContext()
        fresh.hasFolder = false
        #expect(CommandSearch(context: fresh).results(for: "").first?.action == .app(.chooseFolder))
        for context in [playing, CommandContext(), fresh] {
            let found = CommandSearch(context: context).results(for: "")
            #expect((4...9).contains(found.count) && found.allSatisfy(\.isAvailable))
        }
    }

    @Test func theNameOfTheMomentIsFound() {
        var c = playing
        c.active = [.mute, .toggleQueue]
        let now = CommandSearch(context: c)
        #expect(now.results(for: "unmute").first?.title == "Unmute")
        #expect(now.results(for: "hide queue").first?.action == .app(.toggleQueue))
        #expect(now.results(for: ">mute").first?.action == .app(.mute))
    }

    @Test func impossibleCommandsAreDimmedAndKeysAreTheirs() {
        #expect(CommandSearch().results(for: ">next song").first?.isAvailable == false)
        let changed = CommandSearch(context: playing, keys: [.next: KeyPress("n"), .mute: KeyPress?.none])
        #expect(changed.results(for: ">next song").first?.key == KeyPress("n"))
        #expect(changed.results(for: ">mute").first?.key == nil)
        #expect(changed.results(for: ">settings").first?.key == AppCommand.settings.defaultKey)
    }

    @Test func resultsHaveUniqueNames() {
        for text in ["sleep 30", "play next to me", "shuffle", "s", "go to album", "search for mute"] {
            let ids = search.results(for: text).map(\.id)
            #expect(Set(ids).count == ids.count, "\(text)")
        }
    }

    @Test func oddTextIsHarmless() {
        for text in ["\u{0}", "%", "…", "👩‍👩‍👧", ">>>", "“", String(repeating: "a ", count: 50_000), String(repeating: "shufflx", count: 9000), "go to", "play ", "\u{202E}abc"] {
            _ = search.results(for: text)
        }
    }

    @Test func isFast() {
        let texts = ["s", "shuf", "shufle sogns", "visualiser haltone fulscreen", "play next to me", "volume 40", String(repeating: "shufflng ", count: 30)]
        _ = search.results(for: "warm up")
        for text in texts {
            let time = (0..<20).map { _ in ContinuousClock().measure { _ = search.results(for: text) } }.min()!
            #expect(time < .milliseconds(6), "\(text.prefix(30))") // without optimization; the limit for the real app is 2 ms
        }
    }
}

@Suite struct Help {
    @Test func everyCommandIsExplained() {
        let explained = Set(Manual.topics.flatMap(\.commands))
        for command in AppCommand.allCases { #expect(explained.contains(command), "\(command) is missing from the manual") }
        #expect(Manual.topics.flatMap(\.commands).count == explained.count, "a command is explained twice")
        #expect(Set(Manual.topics.map(\.id)).count == Manual.topics.count)
        for topic in Manual.topics { #expect(!topic.title.isEmpty && !topic.paragraphs.isEmpty && topic.paragraphs.allSatisfy { $0.hasSuffix(".") }) }
    }

    @Test func theTextNamesNoKeys() {
        // Keys can be changed, so the text would be wrong.
        for text in Manual.topics.flatMap(\.paragraphs) { #expect(!text.contains { "⌘⌥⇧⌃".contains($0) } && !text.contains("Command+")) }
    }

    @Test func canBeSearched() {
        #expect(Manual.topics(matching: "shuffle").first?.id == "order")
        #expect(Manual.topics(matching: "sleep").contains { $0.id == "stopping" })
        #expect(Manual.topics(matching: "zzzz").isEmpty && Manual.topics(matching: " ").count == Manual.topics.count)
    }
}
