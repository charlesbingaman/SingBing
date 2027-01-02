import Analysis
import AppKit
import Foundation
import LivingColor
import MusicLibrary
import Shared
@testable import SingBing
import SongInfo
import Synchronization
import Testing

@MainActor @Suite struct FillerTests {
    /// Too busy for the first questions. Later it knows no cover.
    final class BusyWeb: WebReading {
        private let log = Mutex<[String]>([])
        let isBusy = Mutex(true)
        var asked: [String] { log.withLock { $0 } }
        func get(_ service: WebService, path: String, query: [(name: String, value: String)]) async throws -> Data {
            log.withLock { $0.append(query.map(\.value).joined(separator: " ")) }
            if isBusy.withLock({ $0 }) { throw WebError.busy }
            throw WebError.notFound
        }
    }
    struct Plugged: PowerSensing {
        var now = Allowance.all
        func allowance() -> Allowance { now }
        func changes() -> AsyncStream<Void> { AsyncStream { _ in } }
    }

    private func library(withDownload: Bool = false) async throws -> (Library, Storage) {
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing filler " + UUID().uuidString, directoryHint: .isDirectory)
        let music = base.appending(path: "Music", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try await Demo.makeLibrary(in: music)
        if withDownload { // An empty file with that ending, as the demo has none.
            let locked = music.appending(path: "Apple Music/Mirela Stone/Undertow", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: locked.appending(path: "01 Breakwater.m4p"))
        }
        let storage = try Storage(root: base.appending(path: "App", directoryHint: .isDirectory), neverInside: [music])
        let library = try Library(storage: storage)
        try await library.use(folder: music)
        _ = try await library.scan()
        return (library, storage)
    }

    /// One "too busy" once ended the search for the whole library.
    @Test func aBusyServiceDoesNotEndTheSearch() async throws {
        let (library, storage) = try await library()
        let missing = Set(try await library.tracks().filter { $0.cover == nil && !$0.album.isEmpty && !$0.shownAlbumArtist.isEmpty && $0.access != .unsupported }.map(\.albumID))
        try #require(missing.count > 1)
        let web = BusyWeb(), ahead = Mutex(0.0)
        let lookups = Lookups(web: web, storage: storage, now: { Date(timeIntervalSinceNow: ahead.withLock { $0 }) })
        let filler = InfoFiller(library: library, lookups: lookups, power: Plugged()) { seconds in
            #expect(web.asked.count == 1, "Nothing else is asked while the service is busy")
            web.isBusy.withLock { $0 = false }
            ahead.withLock { $0 += seconds + 1 }
        }
        await filler.start()
        for album in missing { await filler.look(for: album) }
        #expect(Set(web.asked).count >= missing.count)
    }

    /// On battery only what is on the screen is looked for.
    @Test func onBatteryOnlyWhatIsSeen() async throws {
        let (library, storage) = try await library()
        let missing = Array(Set(try await library.tracks().filter { $0.cover == nil && !$0.album.isEmpty && !$0.shownAlbumArtist.isEmpty && $0.access != .unsupported }.map(\.albumID)))
        let web = BusyWeb()
        web.isBusy.withLock { $0 = false }
        let filler = InfoFiller(library: library, lookups: Lookups(web: web, storage: storage), power: Plugged(now: .next(2)))
        await filler.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(web.asked.isEmpty)
        await filler.look(for: try #require(missing.first))
        let first = web.asked.count
        #expect(first > 0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(web.asked.count == first)
        await filler.stop()
    }

    /// Only downloads are looked up at Apple. The others never ask it.
    @Test func applesCoversAreOnlyForDownloads() async throws {
        let (library, storage) = try await library(withDownload: true)
        let web = BusyWeb(), asked = Mutex<[Track]>([])
        web.isBusy.withLock { $0 = false }
        let missing = try await library.tracks().filter { $0.cover == nil && !$0.album.isEmpty && !$0.shownAlbumArtist.isEmpty && $0.access != .unsupported }
        let filler = InfoFiller(library: library, lookups: Lookups(web: web, storage: storage), power: Plugged(), apple: { track in
            asked.withLock { $0.append(track) }
            return nil
        })
        await filler.start()
        for album in Set(missing.map(\.albumID)) { await filler.look(for: album) }
        #expect(asked.withLock { $0 }.allSatisfy { $0.access == .protected })
        #expect(asked.withLock { $0.count } == 1)
        #expect(!web.asked.isEmpty, "What Apple doesn't have is looked for elsewhere")
        await filler.stop()
    }

    /// Songs without a file: one question for each album, only when somebody looks.
    @Test func coversOfSongsWithoutAFile() async throws {
        let (library, _) = try await library()
        let base = FileManager.default.temporaryDirectory.appending(path: "SingBing list " + UUID().uuidString + ".xml")
        let songs = (1...6).map { ["Track ID": $0, "Name": "Kite \($0)", "Artist": "Mara Flint", "Album": "Box \(($0 - 1) / 2)", "Total Time": 90_000] as [String: Any] }
        let list: [String: Any] = ["Name": "Kites", "Playlist Items": (1...6).map { ["Track ID": $0] }]
        try PropertyListSerialization.data(fromPropertyList: ["Tracks": Dictionary(uniqueKeysWithValues: songs.enumerated().map { ("\($0.offset)", $0.element) }), "Playlists": [list]], format: .xml, options: 0).write(to: base)
        let match = try #require(try await library.match(try PlaylistFile(base).lists).first)
        try await library.takeIn("Kites", key: "kites", items: match.items)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let picture = try #require(bitmap.representation(using: .png, properties: [:])), asked = Mutex<[String]>([])
        let covers = StreamCovers(library: library) { song in
            asked.withLock { $0.append(song.album) }
            return song.album == "Box 2" ? .none : .picture(picture)
        }
        let all = try await library.streams()
        #expect(all.count == 6 && asked.withLock { $0.isEmpty })
        await withTaskGroup { group in for song in all { group.addTask { await covers.look(for: song) } } }
        for song in all { await covers.look(for: song) }
        #expect(asked.withLock { $0.sorted() } == ["Box 0", "Box 1", "Box 2"])
        for _ in 0..<100 where try await library.streams().count(where: { $0.cover != nil }) < 4 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try await library.streams().filter { $0.cover == nil }.map(\.album) == ["Box 2", "Box 2"])
    }

    /// Apple doesn't answer at first: it is asked again while somebody waits, and a few at a time.
    @Test func coversAreAskedForAgain() async throws {
        let (library, _) = try await library(), asked = Mutex<[String: Int]>([:]), busy = Mutex((now: 0, most: 0))
        let covers = StreamCovers(library: library, pause: { _ in try? await Task.sleep(for: .milliseconds(2)) }) { song in
            busy.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            try? await Task.sleep(for: .milliseconds(5))
            busy.withLock { $0.now -= 1 }
            return asked.withLock { $0[song.album, default: 0] += 1; return $0[song.album]! < 3 } ? .noAnswer : .none
        }
        let songs = (0..<12).map { n in var one = Track(path: Track.streamPrefix + "\(n)", access: .protected, title: "Kite \(n)"); (one.artist, one.album) = ("Mara Flint", "Box \(n)"); return one }
        await withTaskGroup { group in for song in songs { group.addTask { await covers.look(for: song) } } }
        #expect(asked.withLock { $0.count == 12 && $0.values.allSatisfy { $0 == 3 } })
        #expect(busy.withLock { $0.most } == 4)
        // Nobody waits any more: it isn't asked on and on.
        await covers.startOver()
        asked.withLock { $0 = ["Box 0": -1000] }
        let row = Task { await covers.look(for: songs[0]) }
        try await Task.sleep(for: .milliseconds(60))
        row.cancel(); await row.value
        try await Task.sleep(for: .milliseconds(60))
        let count = asked.withLock { $0["Box 0"]! }
        try await Task.sleep(for: .milliseconds(100))
        #expect(count > -999 && asked.withLock { $0["Box 0"]! } == count)
    }

    /// Whole playlists of addresses are read once, and again after an import or a day, or if a part was missing.
    @Test func addressesAreKept() async throws {
        let (_, storage) = try await library(), reads = Mutex(0), isWhole = Mutex(false), day = Mutex(0.0)
        let here = AlbumID(artist: "Mara Flint", album: "Box"), gone = AlbumID(artist: "Mara Flint", album: "Kites")
        func book() -> CoverBook {
            CoverBook(storage, power: Plugged(), now: { Date(timeIntervalSince1970: day.withLock { $0 } * 86_400) }) { give in
                reads.withLock { $0 += 1 }
                await give([.init(album: here, address: "https://is1-ssl.mzstatic.com/a/{w}x{h}bb.jpg")])
                return isWhole.withLock { $0 }
            }
        }
        var one = book()
        #expect(await one.address(of: here, side: 600) == nil)
        await one.fill(for: [here])
        #expect(await one.address(of: here, side: 600)?.absoluteString == "https://is1-ssl.mzstatic.com/a/600x600bb.jpg")
        await one.fill(for: [here]); #expect(reads.withLock { $0 } == 1, "Everything is known")
        isWhole.withLock { $0 = true }
        await one.fill(for: [gone]); #expect(reads.withLock { $0 } == 2, "A part was missing")
        one = book()
        #expect(await one.address(of: here, side: 300) != nil)
        await one.fill(for: [gone]); #expect(reads.withLock { $0 } == 2)
        await one.fill(for: [gone], isNew: true); #expect(reads.withLock { $0 } == 3)
        day.withLock { $0 = 1.5 }
        await one.fill(for: [gone]); #expect(reads.withLock { $0 } == 4)
    }

    /// Settings from before a service existed have it switched on. One that was switched off stays off.
    @Test func aNewServiceStartsSwitchedOn() throws {
        let old = try JSONDecoder().decode(Choices.self, from: Data(#"{"services":["musicBrainz","lrclib"]}"#.utf8))
        #expect(old.services == [.musicBrainz, .lrclib, .appleMusic])
        var choices = Choices()
        choices.services.remove(.appleMusic)
        #expect(try JSONDecoder().decode(Choices.self, from: JSONEncoder().encode(choices)).services == choices.services)
    }

    @Test func theSongCanSetTheIntensity() throws {
        var choices = Choices(), before = choices
        #expect(!choices.songSetsEnergy)
        choices.use(.still)
        choices.songSetsEnergy = true
        #expect(!choices.standsStill && choices.hasOwnLook && choices.drivers == .all)
        #expect(try JSONDecoder().decode(Choices.self, from: JSONEncoder().encode(choices)).songSetsEnergy)
        before = choices
        choices.hold(0.35)
        #expect(!choices.songSetsEnergy && choices.energy == 0.35 && choices.lookChange(from: before)?.name == "Calm Colors")
        before.songSetsEnergy = false
        var auto = before
        auto.songSetsEnergy = true
        #expect(auto.lookChange(from: before)?.name == "Automatic Intensity" && before.lookChange(from: auto)?.name == "Intensity")
        choices.takeLook(of: Choices())
        #expect(!choices.hasOwnLook)
    }

    @Test func energyChoosesWhatMoves() {
        var choices = Choices()
        #expect(choices.preset == .standard && choices.drivers == .all && !choices.hasOwnLook)
        #expect(abs(choices.speed - 0.4525) < 0.0001)
        choices.use(.calm)
        #expect(choices.drivers == [.tempo, .sections, .songType] && choices.hasOwnLook)
        choices.set(.beat, true)
        #expect(choices.drivers.contains(.beat))
        choices.use(.still)
        #expect(choices.speed == 0 && choices.strength == 0 && choices.drivers == .beat, "What was switched by hand stays")
        choices.energy = 0.7
        #expect(choices.preset == nil)
        choices.albumPairings["a"] = .echo
        choices.takeLook(of: Choices())
        #expect(!choices.hasOwnLook && choices.albumPairings.count == 1)
    }

    @Test func colorsThatLookTheSameAreNear() {
        let one = Scheme(ground: [0, 0, 0], field1: [0.4, 0.1, 0.1], field2: [0.1, 0.1, 0.4], accent: [0.9, 0.8, 0.2], pairing: .echo)
        var other = one
        other.accent = [0.9, 0.81, 0.2]
        #expect(Likeness.isNear(one, other))
        other.accent = [0.2, 0.8, 0.9]
        #expect(!Likeness.isNear(one, other))
        #expect(abs(Likeness.distance([0, 0, 0], [1, 1, 1]) - 100) < 0.5)
    }

    @Test func selectingSongs() {
        let songs = (1...6).map { Track(path: "\($0).m4a", title: "\($0)") }, picks = Picks()
        var played: Int?
        picks.offer(songs) { played = $0 }
        picks.toggle(songs[1].id)
        picks.extend(to: songs[3].id)
        #expect(picks.chosen.map(\.title) == ["2", "3", "4"])
        #expect(picks.meant(by: songs[2]).count == 3 && picks.meant(by: songs[5]).count == 1)
        #expect(picks.step(1, extends: true) && picks.chosen.count == 4)
        #expect(picks.step(1, extends: false) && picks.chosen.map(\.title) == ["6"])
        #expect(picks.step(1, extends: false) && picks.chosen.map(\.title) == ["6"], "It stops at the end")
        #expect(picks.play() && played == 5)
        #expect(picks.selectAll() && picks.chosen.count == 6)
        picks.offer(Array(songs.prefix(2))) { _ in }
        #expect(picks.ids.isEmpty && !picks.play())
    }
}
