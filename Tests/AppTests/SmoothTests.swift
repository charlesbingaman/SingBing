import AppKit
import AppSecurity
import Commands
@testable import LivingColor
import Metal
@testable import MusicLibrary
import Playback
import Shared
@testable import SingBing
import SwiftUI
import Testing

/// How evenly the whole window moves with 7,000 invented albums: how long the main thread takes for each frame at 120 a second.
/// It only measures, so it is off unless asked for, and the numbers count in a release build only. Nothing plays, and the window lies
/// outside of every screen, where a visualizer doesn't draw. SINGBING_VISUALIZER=halftone draws one 120 times a second beside it.
/// SINGBING_SMOOTH=1 ./test.sh App -c release -Xswiftc -enable-testing --filter SmoothTests
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SINGBING_SMOOTH"] != nil)) final class SmoothTests {
    private var works: [Double] = []
    private static let frame = 1000.0 / 120
    private static func now() -> Double { CACurrentMediaTime() * 1000 }
    /// What the main thread has worked so far, which other programs that run at the same time change little.
    private static func work() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    private func picture(_ i: Int) -> Data? {
        guard let context = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        for k in 0..<12 {
            context.setFillColor(red: Double((i * 37 + k * 53) % 255) / 255, green: Double((i * 91 + k * 17) % 255) / 255, blue: Double((i * 13 + k * 71) % 255) / 255, alpha: 1)
            context.fillEllipse(in: CGRect(x: (i * 31 + k * 97) % 500, y: (i * 57 + k * 41) % 500, width: 260, height: 260))
        }
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [:]) }
    }
    private static let albums = 7_000, songs = 21_000

    private func fill(_ storage: Storage, _ covers: CoverStore) throws {
        let genres = ["Jazz", "Rock", "Electronic", "Classical", "Hip-Hop", "Folk", "Ambient", "Soul"]
        let pictures = (0..<500).compactMap { picture($0).flatMap { covers.keep($0) } }
        let db = try Database(path: try storage.file("library/library.sqlite").path(percentEncoded: false))
        let encoder = JSONEncoder()
        try db.transaction {
            for i in 0..<Self.songs {
                let album = i / 3, artist = album % 2000
                var tags = Tags()
                (tags.title, tags.artist, tags.albumArtist, tags.album) = ("Invented song \(i)", "Invented artist \(artist)", "Invented artist \(artist)", "Invented album \(album)")
                (tags.genre, tags.year, tags.number) = (genres[artist % 8], 1960 + album % 65, i % 3 + 1)
                try db.run("INSERT INTO files(size, modified, inode, access, format, seconds, bit_rate, sample_rate, tags, cover, reader, path, added, uuid) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                           [.int(Int64(4_000_000 + i)), .real(1_700_000_000), .int(Int64(i)), .text(album % 5 == 0 ? "open" : "protected"), .text("m4a"), .real(Double(120 + i % 240)), .int(256), .real(44_100),
                            .text(String(decoding: try encoder.encode(tags), as: UTF8.self)), album % 20 == 0 ? .null : .text(pictures[album * 7 % pictures.count].value), .int(Int64(TagReader.version)),
                            .text("Artist \(artist)/Album \(album)/\(i).m4a"), .real(1_700_000_000 + Double(album)), Value(UUID())])
            }
        }
    }

    /// Every 1/120 s one step, and how long each took until the next could begin.
    private func frames(_ count: Int, _ view: NSView, _ step: (Int) -> Void = { _ in }) async -> [Double] {
        works = []
        var all: [Double] = [], due = Self.now()
        for n in 0..<count {
            let start = Self.now(), before = Self.work()
            step(n)
            view.layoutSubtreeIfNeeded()
            view.window?.displayIfNeeded()
            CATransaction.flush()
            due = max(due + Self.frame, Self.now() + 0.5)
            try? await Task.sleep(for: .milliseconds(due - Self.now()), tolerance: .zero)
            all.append(Self.now() - start)
            works.append(Self.work() - before)
        }
        return all
    }
    private func report(_ what: String, _ all: [Double]) {
        let sorted = all.sorted()
        // Above one and a half frames the screen has shown the same picture twice.
        let late = all.filter { $0 > Self.frame * 1.5 }, missed = all.reduce(0) { $0 + max(0, Int(($1 / Self.frame).rounded()) - 1) }
        let work = works.sorted()
        print("SMOOTH \(what.padding(toLength: 42, withPad: " ", startingAt: 0))" + String(format: " middle %6.1f  95%% %6.1f  worst %7.1f ms  late %3d of %3d, pictures missed %3d | main thread worked %6.0f ms, most in one frame %5.1f", sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], sorted.last ?? 0, late.count, all.count, missed, work.reduce(0, +), work.last ?? 0))
    }
    /// Where the time goes, written beside the numbers. It slows everything down, so its numbers don't count.
    private func sample(_ what: String) -> Process? {
        guard let folder = ProcessInfo.processInfo.environment["SINGBING_SAMPLES"] else { return nil }
        let one = Process()
        one.executableURL = URL(filePath: "/usr/bin/sample")
        one.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "2", "1", "-mayDie", "-file", "\(folder)/\(what.replacing(" ", with: "-").replacing(":", with: "").replacing(",", with: "").replacing("(", with: "").replacing(")", with: "")).txt"]
        one.standardOutput = FileHandle.nullDevice; one.standardError = FileHandle.nullDevice
        try? one.run()
        return one
    }
    private func list(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func look(_ one: NSView) { if let s = one as? NSScrollView, s.frame.width * s.frame.height > (best.map { $0.frame.width * $0.frame.height } ?? 0) { best = s }; one.subviews.forEach(look) }
        look(view)
        return best
    }

    /// The same work as a visualizer that fills the screen, on a thread of its own as in the app.
    private func visualizer() async throws -> Task<Int, Never>? {
        guard let name = ProcessInfo.processInfo.environment["SINGBING_VISUALIZER"], let subject = Painter.Subject.allCases.first(where: { "\($0)" == name }) else { return nil }
        let painter = try await Painter()
        return Task.detached(priority: .userInitiated) {
            let (width, height) = (3456, 2160), plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Painter.plain, width: width, height: height, mipmapped: false)
            (plan.usage, plan.storageMode) = (.renderTarget, .private)
            guard let texture = painter.device.makeTexture(descriptor: plan) else { return 0 }
            var clock = Clockwork(), count = 0, due = ContinuousClock.now
            let input = LivingInput(scheme: .resting).preview
            while !Task.isCancelled {
                clock.step(input, time: Double(count) / 120, elapsed: 1 / 120, levels: [Float](repeating: 0.6, count: 48), isStill: false)
                await painter.draw(subject, clock.frame, on: .init(size: [Float(width), Float(height)], scale: 2), into: texture)?.completed()
                count += 1
                due = max(due + .microseconds(8333), .now)
                try? await Task.sleep(until: due, clock: .continuous)
            }
            return count
        }
    }

    @Test(.timeLimit(.minutes(5))) func numbers() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing smooth " + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let storage = try Storage(root: base, neverInside: [])
        do { let library = try Library(storage: storage); try fill(storage, library.covers); try await library.correct([:]) }
        // A folder that is away: the library shows, and nothing is scanned.
        let away = base.appending(path: "Away", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        try MusicFolder(storage: storage, bookmarks: DemoBookmarks()).choose(away)
        try FileManager.default.removeItem(at: away)
        let app = try AppModel(storage: storage, folder: MusicFolder(storage: storage, bookmarks: DemoBookmarks()), isDemo: true)
        app.player.volume.isMuted = true
        try await AppTests.until("the library") { app.index.all.count == Self.songs && app.browser.shown != nil }
        app.perform(.showLibrary); app.browser.open(.section(.albums))
        try await AppTests.until("albums") { app.browser.shown == .section(.albums) }

        let some = try await app.library.tracks(TrackFilter(), sort: .title).prefix(60)
        app.player.edit { queue, place in _ = queue.play(Array(some), from: QueueSource(kind: .songs, name: "Songs"), startingAt: 0, position: place) }

        let size = CGSize(width: 1728, height: 1080)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let view = NSHostingView(rootView: RootView().environment(app).preferredColorScheme(.dark))
        window.contentView = view
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        let drawing = try await visualizer(), began = ContinuousClock.now
        _ = await frames(120, view)
        print("SMOOTH window \(window.frame) needsFolder \(app.folderStatus) page \(app.page) playing \(app.player.isPlaying) lists \(list(in: view).map { "\($0.frame.size) \($0.documentView?.frame.height ?? 0)" } ?? "none")")
        report("nothing happens", await frames(120, view))

        let only = ProcessInfo.processInfo.environment["SINGBING_ONLY_PHASES"]?.split(separator: ",").map(String.init)
        func counts(_ what: String) -> Bool { only?.contains { what.contains($0) } ?? true }
        func scroll(_ what: String, by step: Double, _ count: Int = 300) async {
            guard counts(what) else { return }
            guard let list = list(in: view) else { return print("SMOOTH no list for", what) }
            let sampler = sample(what)
            defer { sampler?.waitUntilExit() }
            report(what, await frames(count, view) { _ in
                let clip = list.contentView
                clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + step)); list.reflectScrolledClipView(clip)
            })
        }
        func act(_ what: String, _ count: Int = 90, _ body: @escaping () -> Void) async {
            guard counts(what) else { body(); _ = await frames(60, view); return }
            let sampler = sample(what)
            if sampler != nil { _ = await frames(60, view) }
            defer { sampler?.waitUntilExit() }
            var runs: [[Double]] = []
            runs.append(await frames(count, view) { if $0 == 2 { body() } })
            report(what, runs[0])
            _ = await frames(40, view)
        }
        await scroll("albums, scrolled slowly (12 pt)", by: 12)
        await scroll("albums, scrolled fast (70 pt)", by: 70)
        await act("filter: Local") { app.perform(.showLocalOnly) }
        await act("filter: Apple Music") { app.perform(.showAppleMusicOnly) }
        await act("filter: All") { app.perform(.showAllMusic) }
        await act("albums as a list") { app.settings.choices.albumView = .list }
        await scroll("album list, fast", by: 70)
        await act("albums as a grid") { app.settings.choices.albumView = .grid }
        await act("queue closes") { app.perform(.toggleQueue) }
        await act("queue opens") { app.perform(.toggleQueue) }
        await act("appearance opens") { app.perform(.toggleAppearance) }
        await act("appearance closes") { app.perform(.toggleAppearance) }
        await act("search opens") { app.perform(.commandSearch) }
        await act("search closes") { app.closePanel() }
        await act("to Now Playing") { app.perform(.showNowPlaying) }
        await act("to the library") { app.perform(.showLibrary) }
        await act("to Playlists") { app.perform(.showPlaylists) }
        await act("to the library again") { app.perform(.showLibrary) }
        await act("an album opens") { if let one = app.index.all.values.first { app.open(.album(one.albumID)) } }
        await act("back to the albums") { app.perform(.goBack) }
        await act("songs") { app.open(.section(.songs)) }
        await scroll("songs, slowly", by: 12)
        await scroll("songs, fast", by: 70)
        await act("artists") { app.open(.section(.artists)) }
        await scroll("artists, fast", by: 70)
        drawing?.cancel()
        if let drawing { print("SMOOTH the visualizer drew \(await drawing.value) pictures in \(ContinuousClock.now - began)") }
        #expect(!app.player.isPlaying)
    }
}
