import Foundation
import Shared
import Speech
@testable import SongParts
import TestSupport
import Testing

/// Gives each part a fixed share of the sound, and leaves a tenth over that belongs to none.
struct Shares: PartsSplitting {
    let piece = 11 * 44100
    func split(_ sound: StereoSound) -> [StereoSound] {
        [Float(0.3), 0.1, 0.2, 0.3].map { share in (sound.left.map { $0 * share }, sound.right.map { $0 * share }) }
    }
}

@Suite struct SongPartsTests {
    static func tone(_ seconds: Double) -> SongSound {
        let all = (0..<Int(seconds * 44100)).map { Float(0.4 * sin(Double($0) * 2 * .pi * 330 / 44100)) }
        return SongSound(left: all, right: all.map { -$0 / 2 })
    }
    static func split(_ sound: SongSound, from seconds: Double = 0) throws -> SplitSong {
        let song = try SplitSong(frames: sound.left.count, piece: Shares().piece)
        while let slot = song.nextSlot(from: seconds) { song.split(slot, of: sound, with: Shares()) }
        return song
    }

    @Test func partsAddUpToTheSong() throws {
        let sound = Self.tone(31.3), song = try Self.split(sound, from: 14)
        #expect(song.isReady && song.progress == 1)
        var most: Float = 0
        for i in 0..<song.frames {
            var left: Float = 0, right: Float = 0
            for p in 0..<4 { left += Float(song.parts[i * 8 + p * 2]); right += Float(song.parts[i * 8 + p * 2 + 1]) }
            most = max(most, abs(left / SplitSong.full - sound.left[i]), abs(right / SplitSong.full - sound.right[i]))
        }
        #expect(most < 3 / SplitSong.full, "Four rounded numbers, and nothing of what the model left over")
    }

    @Test func beginsWhereTheSongIs() throws {
        let sound = Self.tone(31), song = try SplitSong(frames: sound.left.count, piece: Shares().piece)
        let slot = try #require(song.nextSlot(from: 20))
        #expect(!song.has(seconds: 20))
        song.split(slot, of: sound, with: Shares())
        #expect(song.has(seconds: 20) && !song.has(seconds: 2) && !song.isReady)
        #expect(song.nextSlot(from: 20).map { $0 > slot } == true)
    }

    @Test func seesWhenSomebodySings() throws {
        var sound = Self.tone(24)
        for i in 0..<(12 * 44100) { sound.left[i] = 0; sound.right[i] = 0 }
        let sung = try Self.split(sound).whenSung()
        #expect(!sung(5) && sung(18))
    }

    @Test func appleMusicIsTurnedAwayByItsNameAlone() async {
        // There is no such file. It is refused before anybody looks.
        for name in ["/nowhere/a.m4p", "/nowhere/b.movpkg", "/nowhere/c.M4P"] {
            await #expect(throws: PartsTrouble.protected) { try await SongSound(URL(filePath: name)) }
        }
    }

    @Test func otherRatesAreReadAt44100() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for rate in [44100.0, 48000, 96000] {
            let file = folder.appending(path: "\(Int(rate)).wav")
            try Songs.wav(at: file, seconds: 2, rate: rate)
            let sound = try await SongSound(file)
            #expect(abs(sound.seconds - 2) < 0.002, "\(rate)")
        }
    }

    @Test func aMissingModelIsSaid() {
        #expect(throws: PartsTrouble.noModel) { try Splitter(package: URL(filePath: "/nowhere.mpsgraphpackage")) }
    }

    @Test func wordsShareTheirLine() throws {
        let lyrics = Lyrics(lines: [.init(start: 1, text: "Down by the harbour"), .init(start: 4, text: ""), .init(start: 9, text: "the lamps are low")], source: "File")
        let words = try #require(SungWords(lyrics, length: 20))
        #expect(words.lines.count == 2 && words.lines[0].start == 1 && words.lines[0].end <= 4)
        #expect(words.lines[0].words.map(\.text) == ["Down", "by", "the", "harbour"])
        #expect(SungWords(Lyrics(lines: [.init(start: nil, text: "No times")], source: "File"), length: 20) == nil)
        // What was heard puts each word at its own moment, also where one was misheard.
        let heard = [("down", 1.4), ("by", 1.9), ("a", 2.2), ("harbor", 2.5), ("the", 9.5), ("lamps", 9.8), ("are", 10.4), ("low", 10.8)].map { SungWords.Word(text: $0.0, start: $0.1, end: $0.1 + 0.3, sure: 1) }
        let timed = words.timed(by: heard)
        #expect(!words.lines.contains(where: \.isHeard) && timed.words.lines.allSatisfy(\.isHeard), "Only heard words light one by one")
        #expect(timed.share > 0.8 && timed.words.lines[0].words[0].start == 1.4 && timed.words.lines[1].words[3].start == 10.8)
        #expect(zip(timed.words.lines[0].words, timed.words.lines[0].words.dropFirst()).allSatisfy { $0.start <= $1.start })
    }

    nonisolated static func canHear() async -> Bool { await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" } }
    /// An app that never asked macOS for the language is refused, although the Mac has it. That was every copy of SingBing, and no
    /// word had its own time. Here the request is taken back first, so the listener has to make it again.
    @Test(.enabled("This Mac has Apple's English speech model") { await canHear() }) func itListensInAnAppThatNeverAsked() async throws {
        let us = Locale(identifier: "en-US")
        for one in await AssetInventory.reservedLocales { _ = await AssetInventory.release(reservedLocale: one) }
        try #require(await !SongListener.isInstalled(us))
        let sound = try await Self.spoken("The little boat went down the river in the morning"), quiet = [Float](repeating: 0, count: 2 * 44100)
        let words = try await SongListener.hear(quiet + sound + quiet)
        #expect(words.contains { $0.text.lowercased().contains("river") }, "\(words.map(\.text))")
        // And each word when it comes, not before the voice sets in and not after it ends.
        let first = Double((sound.firstIndex { abs($0) > 0.02 } ?? 0)) / 44100 + 2
        #expect(abs((words.first?.start ?? 0) - first) < 0.35, "\(words.first?.start ?? 0) instead of \(first)")
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.start < $1.start })
    }
    /// A sentence in one of the Mac's own voices, one channel at 44.1 kHz. It is written to a file, and nothing plays.
    private static func spoken(_ text: String) async throws -> [Float] {
        let file = FileManager.default.temporaryDirectory.appending(path: "SingBing-" + UUID().uuidString + ".wav"), say = Process()
        defer { try? FileManager.default.removeItem(at: file) }
        (say.executableURL, say.arguments) = (URL(filePath: "/usr/bin/say"), ["-o", file.path, "--data-format=LEI16@44100", text])
        try say.run(); say.waitUntilExit()
        try #require(say.terminationStatus == 0)
        return try await SongSound(file).left
    }
}
