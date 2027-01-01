import AppKit
import AppSecurity
@testable import MusicLibrary
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// The app with 15,000 invented songs, 1,300 albums and 600 artists: rows in the library, no files. It only measures, so it is off
/// unless asked for, and the numbers count in a release build only:
/// SINGBING_LARGE=1 ./test.sh App -c release -Xswiftc -enable-testing --skip AppTests.AppTests --skip RestartTests
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SINGBING_LARGE"] != nil)) struct LargeLibraryTests {
    private static let clock = ContinuousClock()
    private static func ms(_ time: Duration) -> Double { Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15 }

    /// How long it takes, and the longest time in which the main thread could do nothing else. The middle of several runs.
    @discardableResult
    private func measure(_ what: String, runs: Int = 5, _ body: () async throws -> Void, between: () async -> Void = {}) async rethrows -> Double {
        var times: [Double] = [], gaps: [Double] = []
        for _ in 0..<runs {
            await between()
            try? await Task.sleep(for: .milliseconds(60))
            let probe = Probe()
            let start = Self.clock.now
            try await body()
            times.append(Self.ms(Self.clock.now - start))
            try? await Task.sleep(for: .milliseconds(5))
            gaps.append(probe.stop())
        }
        let (time, gap) = (times.sorted()[runs / 2], gaps.sorted()[runs / 2])
        print("LARGE \(what.padding(toLength: 44, withPad: " ", startingAt: 0)) \(String(format: "%8.1f ms, main thread busy %7.1f ms, worst %7.1f ms", time, gap, times.max() ?? 0))")
        return time
    }

    @MainActor private final class Probe {
        private var longest = 0.0, last = ContinuousClock().now
        private var task: Task<Void, Never>?
        init() {
            task = Task { [weak self] in while !Task.isCancelled { self?.look(); try? await Task.sleep(for: .milliseconds(1)) } }
        }
        private func look() { let now = ContinuousClock().now; longest = max(longest, LargeLibraryTests.ms(now - last)); last = now }
        func stop() -> Double { look(); task?.cancel(); return longest }
    }

    private func picture(_ i: Int) -> Data? {
        guard let context = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        for k in 0..<12 {
            context.setFillColor(red: Double((i * 37 + k * 53) % 255) / 255, green: Double((i * 91 + k * 17) % 255) / 255, blue: Double((i * 13 + k * 71) % 255) / 255, alpha: 1)
            context.fillEllipse(in: CGRect(x: (i * 31 + k * 97) % 500, y: (i * 57 + k * 41) % 500, width: 260, height: 260))
        }
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [:]) }
    }

    private func fill(_ storage: Storage, _ covers: CoverStore) throws {
        let words = ["Harbor", "Paper", "Winter", "Signal", "Copper", "Velvet", "Orchard", "Static", "Lantern", "Meridian", "Hollow", "Silver", "Distant", "River", "Glass", "Cinder", "Marble", "Echo", "Saffron", "Northern",
                     "Quiet", "Electric", "Salt", "Midnight", "Garden", "Engine", "Feather", "Atlas", "Crimson", "Tidal"]
        func name(_ i: Int, _ count: Int) -> String { (0..<count).map { words[(i / Int(pow(30.0, Double($0))) + $0 * 7 + i * $0) % 30] }.joined(separator: " ") }
        let genres = ["Jazz", "Rock", "Electronic", "Classical", "Hip-Hop", "Folk", "Ambient", "Soul", "Pop", "Metal", "Blues", "Country"]
        let pictures = (0..<300).compactMap { picture($0).flatMap { covers.keep($0) } }
        let db = try Database(path: try storage.file("library/library.sqlite").path(percentEncoded: false))
        let encoder = JSONEncoder()
        try db.transaction {
            for i in 0..<15_000 {
                let album = i * 1300 / 15_000, artist = album % 600
                var tags = Tags()
                (tags.title, tags.artist, tags.albumArtist, tags.album) = ("\(name(i, 3)) \(i)", "\(name(artist, 2)) \(artist)", "\(name(artist, 2)) \(artist)", "\(name(album * 11, 2)) \(album)")
                (tags.composer, tags.genre, tags.year, tags.number) = ("\(name(album % 400 + 90, 2)) Writer", genres[artist % 12], 1960 + album % 65, i % 12 + 1)
                try db.run("INSERT INTO files(size, modified, inode, access, format, seconds, bit_rate, sample_rate, tags, cover, reader, path, added, uuid) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                           [.int(Int64(4_000_000 + i)), .real(1_700_000_000), .int(Int64(i)), .text(i % 20 == 0 ? "protected" : "open"), .text("m4a"), .real(Double(120 + i % 240)), .int(256), .real(44_100),
                            .text(String(decoding: try encoder.encode(tags), as: UTF8.self)), album % 10 == 0 ? .null : .text(pictures[album % pictures.count].value), .int(Int64(TagReader.version)),
                            .text("Artist \(artist)/Album \(album)/\(i).m4a"), .real(1_700_000_000 + Double(album)), Value(UUID())])
            }
        }
    }

    private func onScreen(_ app: AppModel, _ body: (NSView) async -> Void) async {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1700, height: 860), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: LibraryPage().environment(app).preferredColorScheme(.dark))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(500))
        await body(view)
        window.contentView = nil
    }

    private func draw(_ what: String, _ app: AppModel) async {
        await measure("first drawing of " + what, runs: 3) {
            let size = CGSize(width: 1700, height: 860)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = NSHostingView(rootView: LibraryPage().environment(app).preferredColorScheme(.dark))
            view.frame = CGRect(origin: .zero, size: size)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: bitmap) }
            window.contentView = nil
        }
    }

    @Test(.timeLimit(.minutes(5))) func numbers() async throws {
        _ = NSApplication.shared
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing large " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let storage = try Storage(root: base, neverInside: [])
        do {
            let library = try Library(storage: storage)
            try fill(storage, library.covers)
            await measure("rebuilding the lists, after a correction", runs: 3) { try? await library.correct([:]) }
        }
        // Without a folder nothing is scanned, so the invented rows stay.
        let app = try AppModel(storage: storage, folder: MusicFolder(storage: storage, bookmarks: DemoBookmarks()), isDemo: true)
        app.player.volume.isMuted = true
        try await AppTests.until("the library") { app.index.all.count == 15_000 && app.browser.shown != nil }
        print("LARGE songs \(app.index.all.count), albums \(try await app.library.albums().count), artists \(try await app.library.artists().count)")
        let tracks = try await app.library.tracks()
        await measure("library.tracks") { _ = try? await app.library.tracks() }
        await measure("TrackIndex.fill") { await index(app, tracks) }
        await measure("AppModel.refresh") { await app.refresh() }
        for (name, place) in [("albums", Place.section(.albums)), ("songs", .section(.songs)), ("artists", .section(.artists)), ("needs review", .section(.needsReview)), ("one album", .album(tracks[7000].albumID)), ("one artist", .artist(tracks[7000].artist)), ("one genre", .genre("Jazz"))] {
            await measure("Browser, " + name) {
                app.browser.open(place)
                while app.browser.shown != place { await Task.yield() }
            } between: {
                app.browser.open(.section(.genres))
                while app.browser.shown != .section(.genres) { await Task.yield() }
            }
        }
        for text in ["h", "ha", "har", "harb", "harbor", "harbor pa", "harbor paper 12"] { await measure("search \u{201C}\(text)\u{201D}") { _ = try? await app.library.search(text, limit: 5) } }
        app.browser.open(.section(.albums)); try await AppTests.until("albums") { app.browser.shown == .section(.albums) }
        await draw("the album grid", app)
        app.browser.open(.section(.songs)); try await AppTests.until("songs") { app.browser.shown == .section(.songs) }
        await draw("the song list", app)
        app.browser.open(.section(.artists)); try await AppTests.until("artists") { app.browser.shown == .section(.artists) }
        await draw("the artists", app)
        for (name, section) in [("album grid", LibrarySection.albums), ("song list", .songs)] {
            app.browser.open(.section(section)); try await AppTests.until(name) { app.browser.shown == .section(section) }
            await onScreen(app) { view in
                await measure("a refresh under the " + name) { await app.refresh(); try? await Task.sleep(for: .milliseconds(120)); view.layoutSubtreeIfNeeded() }
                await measure("a recorded play under the " + name) { try? await app.library.recordPlay(tracks[0].id); try? await Task.sleep(for: .milliseconds(200)); view.layoutSubtreeIfNeeded() }
            }
        }
        await measure("a queue of every song", runs: 3) { app.player.edit { queue, place in _ = queue.play(tracks, from: QueueSource(kind: .songs, name: "Songs"), startingAt: 10, position: place) } }
        await measure("the next song in it") { app.player.edit { queue, _ in queue.next() } }
        await measure("undo in it") { app.player.undo() }
        #expect(!app.player.isPlaying)
    }

    private func index(_ app: AppModel, _ tracks: [Track]) async { await app.index.fill(tracks) }

    /// How often the lists are read again while a folder is read for the first time.
    @Test func firstScan() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing scan " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let music = base.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        let library = try Library(storage: try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music]))
        let changes = await library.changes()
        let counter = Task { var seen = [Int](repeating: 0, count: 2); for await c in changes { if case .updated = c { seen[0] += 1 } else { seen[1] += 1 } }; return seen }
        try await library.use(folder: music)
        try await library.scan()
        try await Task.sleep(for: .milliseconds(200))
        counter.cancel()
        print("LARGE first scan of 76 songs: updated, reading =", await counter.value)
    }
}
