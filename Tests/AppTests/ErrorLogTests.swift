import AppKit
import Foundation
import Shared
@testable import SingBing
import SwiftUI
import Testing

extension OneApp {
@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct ErrorLogTests {
    @Test func itKeepsNoNames() {
        #expect(ErrorLog.withoutNames("The file “Ninth Floor.m4a” couldn't be opened.") == "The file “…” couldn't be opened.")
        #expect(ErrorLog.withoutNames("Cocoa 4: no such file /Users/someone/Ninth Floor.mp3\nPOSIX 2: gone") == "Cocoa 4: no such file (a file)\nPOSIX 2: gone")
    }

    @Test func itCountsAndForgets() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try Storage(root: folder, neverInside: []), log = ErrorLog(storage), start = Date(timeIntervalSince1970: 1000)
        for i in 0..<3 { log.add("One", "Same", at: start + Double(i)) }
        #expect(log.entries.count == 1 && log.entries[0].count == 3 && log.text.contains("(3 times)"))
        log.add("One", "Same", at: start + 5000)
        for i in 0..<300 { log.add("Two", "\(i)", at: start + 6000) }
        #expect(log.entries.count == ErrorLog.most && log.entries[0].details == "299")
        try await Task.sleep(for: .milliseconds(600))
        #expect(ErrorLog(storage).entries == log.entries)
        log.clear()
        #expect(log.entries.isEmpty)
    }

    /// A problem has both buttons, and Details opens the log.
    @Test func aProblemLeadsToTheLog() async throws {
        let app = try await AppTests.app()
        app.errors.add("Apple Music, starting a song", "MPMusicPlayerControllerErrorDomain 6: Failed to prepare to play\nSingBing tried again by itself.")
        app.errors.add("Apple Music, looking up a song", "Apple answered 503, code 50300: Service Unavailable\nSaid: Apple Music has a problem right now.")
        app.say("Harbor Lights couldn't be played. Apple's player couldn't start it.", isProblem: true, action: .init(title: "Try again") {}, more: .init(title: "Details") { app.perform(.errorLog) })
        for (name, size) in [("wide", 1500.0), ("narrow", 820)] {
            let hand = DragTests.Hand(app, CGSize(width: size, height: 900))
            defer { hand.close() }
            try await hand.settle(0.6)
            try hand.picture("problem-" + name)
        }
        let chosen = UserDefaults.standard.string(forKey: "helpTopic")
        defer { UserDefaults.standard.set(chosen, forKey: "helpTopic") }
        // The window brought its own way to open others.
        var opened: [Windows] = []
        app.openWindow = { opened.append($0) }
        app.pressNotice(\.more)
        #expect(opened == [.help] && app.notice == nil && UserDefaults.standard.string(forKey: "helpTopic") == HelpWindow.errorLog)
        let help = DragTests.Hand(HelpWindow().environment(app), CGSize(width: 940, height: 700))
        defer { help.close() }
        try await help.settle(0.6)
        try help.picture("error-log")
    }
}
}
