import Foundation
import Shared
import Synchronization
import Testing
import TestSupport
@testable import SongInfo

/// Answers from memory, and remembers what was asked. Nothing in these tests reaches the network.
final class FakeWeb: WebReading {
    struct Request: Sendable { let service: WebService; let path: String; let query: [String: String] }
    private let log = Mutex<[Request]>([])
    private let reply: @Sendable (Request) throws -> Data
    init(_ reply: @escaping @Sendable (Request) throws -> Data) { self.reply = reply }
    var asked: [Request] { log.withLock { $0 } }
    func get(_ service: WebService, path: String, query: [(name: String, value: String)]) async throws -> Data {
        let request = Request(service: service, path: path, query: Dictionary(query.map { ($0.name, $0.value) }) { $1 })
        log.withLock { $0.append(request) }
        try await Task.sleep(for: .milliseconds(5))
        return try reply(request)
    }
}

/// Made-up artists, in the shape the services reply in (looked up on 2027-01-01).
enum Replies {
    static let release = "11111111-1111-4111-8111-111111111111", group = "22222222-2222-4222-8222-222222222222"
    static let artist = "33333333-3333-4333-8333-333333333333"
    static let credited = #"[{"name":"The Paper Lanterns","joinphrase":"","artist":{"id":"\#(artist)","name":"The Paper Lanterns"}}]"#
    static let found = #"""
    {"count":2,"releases":[
     {"id":"44444444-4444-4444-8444-444444444444","title":"Slow Tides: A Tribute","status":"Official","track-count":12,"artist-credit":\#(credited),"release-group":{"id":"\#(group)"}},
     {"id":"\#(release)","title":"Slow Tides","status":"Official","date":"1994","track-count":2,"artist-credit":\#(credited),"release-group":{"id":"\#(group)"}}]}
    """#
    static let details = #"""
    {"id":"\#(release)","title":"Slow Tides","date":"1994","artist-credit":\#(credited),"genres":[],"relations":[
      {"type":"mastering","target-type":"artist","attributes":[],"artist":{"id":"x","name":"Mo Finch"}}],
     "release-group":{"id":"\#(group)","first-release-date":"1987-05-01","genres":[{"name":"jazz","count":4},{"name":"dream pop","count":9}]},
     "media":[{"position":1,"tracks":[
      {"position":1,"title":"Harbor","recording":{"relations":[
        {"type":"instrument","attributes":["drums (drum set)","guest"],"artist":{"id":"y","name":"Ana Reed"}},
        {"type":"phonographic copyright","artist":{"id":"z","name":"Some Label"}},
        {"type":"performance","work":{"relations":[{"type":"composer","artist":{"id":"q","name":"Bo Lind"}},{"type":"other version","work":{}}]}}]}},
      {"position":2,"title":"Lantern","recording":{}}]}]}
    """#
    static func links(_ number: String) -> String { #"{"relations":[{"type":"discogs","url":{"resource":"https://x.test/1"}},{"type":"wikidata","url":{"resource":"https://www.wikidata.org/wiki/\#(number)"}}]}"# }
    static let pages = #"""
    {"query":{"pages":[
     {"title":"Slow Tides","index":2,"extract":"Slow Tides is an album by the Paper Lanterns.\n\n\nIt was made in a shed.","canonicalurl":"https://en.wikipedia.org/wiki/Slow_Tides","pageprops":{"wikibase_item":"Q7"}},
     {"title":"Slow Tides (film)","index":1,"extract":"Slow Tides is a film.","canonicalurl":"https://en.wikipedia.org/wiki/Slow_Tides_(film)","pageprops":{"wikibase_item":"Q8"}}]}}
    """#
    static func lyrics(_ title: String = "Harbor") -> String { #"{"trackName":"\#(title)","artistName":"The Paper Lanterns","plainLyrics":"la\nla","syncedLyrics":"[00:01.50] la\n[00:03.00] la la"}"# }

    static func usual(_ request: FakeWeb.Request) throws -> Data {
        switch (request.service, request.path) {
        case (.musicBrainz, "/ws/2/release"): Data(found.utf8)
        case (.musicBrainz, "/ws/2/release/" + release): Data(details.utf8)
        case (.musicBrainz, "/ws/2/release-group/" + group): Data(links("Q7").utf8)
        case (.wikipedia, _): Data(pages.utf8)
        case (.lrclib, _): Data(lyrics().utf8)
        case (.coverArtArchive, _): throw WebError.notFound
        default: throw WebError.failed
        }
    }
}

@Suite struct LookupsTests {
    let all = Set(WebService.allCases)
    func storage() throws -> Storage { try Storage(root: Songs.folder(), neverInside: []) }
    func track(_ change: (inout Track) -> Void = { _ in }) -> Track {
        var track = Track(path: "Paper Lanterns/Private Folder/01 Harbor.m4a", title: "Harbor")
        (track.artist, track.album, track.number, track.seconds) = ("The Paper Lanterns", "Slow Tides (Deluxe Edition)", 1, 200.4)
        change(&track)
        return track
    }

    @Test func creditsNameWritersPlayersAndMakers() async throws {
        let lookups = Lookups(web: FakeWeb(Replies.usual), storage: try storage(), services: all)
        #expect(await lookups.credits(for: track()) == [Credit(name: "Bo Lind", role: "Composer"), Credit(name: "Ana Reed", role: "Drums"), Credit(name: "Mo Finch", role: "Mastering")])
    }

    @Test func correctionFillsGapsOnly() async throws {
        let lookups = Lookups(web: FakeWeb(Replies.usual), storage: try storage(), services: all)
        let empty = try #require(await lookups.correction(for: track()))
        #expect((empty.year, empty.genre, empty.composer, empty.albumArtist) == (1987, "Dream Pop", "Bo Lind", "The Paper Lanterns"))
        #expect(empty.title == nil && empty.album == nil && empty.number == nil && empty.origin == .service)
        let full = track { ($0.year, $0.genre, $0.disc, $0.composer, $0.albumArtist) = (2001, "Folk", 1, "Me", "Paper Lanterns") }
        #expect(await lookups.correction(for: full) == nil)
    }

    @Test func albumNoteIsTheLinkedPage() async throws {
        let lookups = Lookups(web: FakeWeb(Replies.usual), storage: try storage(), services: all)
        let note = try #require(await lookups.album(for: track()))
        #expect(note.text == "Slow Tides is an album by the Paper Lanterns.\n\nIt was made in a shed.")
        #expect(note.page?.absoluteString == "https://en.wikipedia.org/wiki/Slow_Tides")
        // Without MusicBrainz, the words of the page decide.
        let alone = Lookups(web: FakeWeb(Replies.usual), storage: try storage(), services: [.wikipedia])
        #expect(await alone.album(for: track()) == note)
    }

    @Test func aBusySearchIsNotAnAnswer() async throws {
        let busy = Mutex(true)
        let web = FakeWeb { request in
            request.service == .wikipedia && busy.withLock { $0 } ? Data(#"{"error":{"code":"search-too-busy","info":"Later"}}"#.utf8) : try Replies.usual(request)
        }
        let lookups = Lookups(web: web, storage: try storage(), services: all)
        #expect(await lookups.album(for: track()) == nil)
        busy.withLock { $0 = false }
        await lookups.tryAgain()
        #expect(await lookups.album(for: track()) != nil)
    }

    @Test func noPageIsBetterThanAWrongOne() throws {
        func page(_ title: String, _ text: String, _ number: String? = nil) -> Wikipedia.Reply.Page { .init(title: title, extract: text, pageprops: .init(item: number)) }
        #expect(!Wikipedia.fits(page("Slow Tides", "Slow Tides is an album by Other People."), "Slow Tides", .album(artist: "The Paper Lanterns"), nil))
        #expect(!Wikipedia.fits(page("Slow Tides", "An album by the Paper Lanterns.", "Q9"), "Slow Tides", .album(artist: "The Paper Lanterns"), "Q7"))
        #expect(!Wikipedia.fits(page("Mercury", "Mercury is a planet."), "Mercury", .artist, nil))
        #expect(Wikipedia.fits(page("Mercury (band)", "Mercury is an English band."), "Mercury", .artist, nil))
    }

    @Test func lyricsHaveTimes() async throws {
        let lookups = Lookups(web: FakeWeb(Replies.usual), storage: try storage(), services: all)
        let lyrics = try #require(await lookups.lyrics(for: track()))
        #expect(lyrics.isSynced && lyrics.source == "LRCLIB" && lyrics.lines.map(\.start) == [1.5, 3])
    }

    @Test func lyricsOfAnotherSongAreRefused() async throws {
        let lookups = Lookups(web: FakeWeb { _ in Data(Replies.lyrics("Something Else").utf8) }, storage: try storage(), services: all)
        #expect(await lookups.lyrics(for: track()) == nil)
    }

    @Test func onlyNamesAndLengthAreSent() async throws {
        let web = FakeWeb(Replies.usual)
        let lookups = Lookups(web: web, storage: try storage(), services: all)
        let song = track()
        _ = await (lookups.lyrics(for: song), lookups.credits(for: song), lookups.album(for: song), lookups.cover(for: song), lookups.correction(for: song))
        let sent = web.asked.flatMap { [$0.path] + $0.query.values }.joined(separator: " ")
        for secret in ["Private Folder", "m4a", song.id.description, NSUserName(), NSFullUserName(), "@"] where !secret.isEmpty { #expect(!sent.contains(secret)) }
        let query = try #require(web.asked.first { $0.service == .lrclib }?.query)
        #expect(query == ["track_name": "Harbor", "artist_name": "The Paper Lanterns", "album_name": "Slow Tides (Deluxe Edition)", "duration": "200"])
    }

    @Test func eachThingIsAskedOnce() async throws {
        let (web, storage) = (FakeWeb(Replies.usual), try storage())
        let lookups = Lookups(web: web, storage: storage, services: all)
        await withTaskGroup { group in for _ in 0..<20 { group.addTask { _ = await lookups.credits(for: track()) } } }
        #expect(web.asked.count == 2)
        #expect(await lookups.cover(for: track()) == nil)
        #expect(await lookups.cover(for: track()) == nil)
        #expect(web.asked.count == 3)
        // After a restart, without a network.
        let offline = FakeWeb { _ in throw WebError.offline }
        let later = Lookups(web: offline, storage: storage, services: all)
        #expect(await later.credits(for: track()).count == 3)
        #expect(offline.asked.isEmpty)
    }

    @Test func oldAnswersStayWithoutANetwork() async throws {
        let storage = try storage()
        _ = await Lookups(web: FakeWeb(Replies.usual), storage: storage, services: all).credits(for: track())
        let offline = FakeWeb { _ in throw WebError.offline }
        let later = Lookups(web: offline, storage: storage, services: all, now: { Date() + 400 * 86_400 })
        #expect(await later.credits(for: track()).count == 3)
        #expect(await later.credits(for: track()).count == 3)
        // Offline is noticed once, not at every song.
        #expect(offline.asked.count == 1)
        await later.tryAgain()
        _ = await later.credits(for: track())
        #expect(offline.asked.count == 2)
    }

    @Test func switchedOffMeansNotAskedAndNotShown() async throws {
        let (web, storage) = (FakeWeb(Replies.usual), try storage())
        let lookups = Lookups(web: web, storage: storage, services: [])
        #expect(await lookups.lyrics(for: track()) == nil)
        #expect(await lookups.credits(for: track()).isEmpty)
        #expect(await lookups.artist(named: "The Paper Lanterns") == nil)
        #expect(web.asked.isEmpty)
        await lookups.use([.lrclib])
        #expect(await lookups.lyrics(for: track()) != nil)
        await lookups.use([])
        #expect(await lookups.lyrics(for: track()) == nil)
    }

    @Test func forgettingAsksAgain() async throws {
        let web = FakeWeb(Replies.usual)
        let lookups = Lookups(web: web, storage: try storage(), services: all)
        _ = await lookups.lyrics(for: track())
        try await lookups.forgetEverything()
        _ = await lookups.lyrics(for: track())
        #expect(web.asked.count == 2)
    }

    @Test(arguments: ["", "  ", "Unknown Artist", "unknown", "Untitled", "Track 01", "Audio Track 3", "New Recording 12", "???", String(repeating: "a", count: 300)])
    func namelessSongsAreNotAskedAbout(_ name: String) async throws {
        let web = FakeWeb(Replies.usual)
        let lookups = Lookups(web: web, storage: try storage(), services: all)
        let song = track { ($0.title, $0.album) = (name, name) }
        _ = await (lookups.lyrics(for: song), lookups.credits(for: song), lookups.cover(for: song), lookups.artist(named: name))
        #expect(web.asked.isEmpty)
    }

    @Test(arguments: ["", "{}", "[]", "null", "{\"releases\":[{}]}", "{\"query\":{\"pages\":3}}", "\u{0}\u{1}", String(repeating: "[", count: 100_000)])
    func brokenRepliesGiveNothing(_ reply: String) async throws {
        let lookups = Lookups(web: FakeWeb { _ in Data(reply.utf8) }, storage: try storage(), services: all)
        #expect(await lookups.lyrics(for: track()) == nil)
        #expect(await lookups.credits(for: track()).isEmpty)
        #expect(await lookups.album(for: track()) == nil)
        #expect(await lookups.artist(named: "The Paper Lanterns") == nil)
    }

    @Test func coversAreChecked() async throws {
        func lookups(_ picture: Data) throws -> Lookups {
            Lookups(web: FakeWeb { $0.service == .coverArtArchive ? picture : try Replies.usual($0) }, storage: try storage(), services: all)
        }
        let good = try picture()
        #expect(try await lookups(good).cover(for: track()) == good)
        #expect(try await lookups(Data("<svg onload='x'/>".utf8)).cover(for: track()) == nil)
    }

    private func picture() throws -> Data {
        try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
    }
}

@Suite struct MatchingTests {
    @Test func extrasDoNotCount() {
        #expect(Matching.plain("Slow Tides (Deluxe Edition) [2011 Remaster]") == "Slow Tides")
        #expect(Matching.plain("Slow Tides - Single") == "Slow Tides")
        #expect(Matching.plain("Slow Tides (Live)") == "Slow Tides (Live)")
        #expect(Matching.plain("(Deluxe)") == "(Deluxe)")
        #expect(Matching.same("Hōkūleʻa & Friends", "Hokule'a and friends"))
        #expect(!Matching.same("???", "!!!"))
    }

    @Test func aNameIsNeverASearchCommand() {
        #expect(MusicBrainz.phrase(#"x" OR artist:"y\"#) == #""x\" OR artist:\"y\\""#)
        #expect(!MusicBrainz.isID("../../../etc/passwd"))
    }

    @Test func timesOfLyrics() {
        let lines = LRC.lines("[ti:Name]\n[offset:+500]\n[00:10.00][01:00.5]chorus\n[00:02]<00:02.10>first <00:02.50>words\nno time\n[99:99]bad\n[00:20.00]")
        #expect(lines == [.init(start: 1.5, text: "first words"), .init(start: 9.5, text: "chorus"), .init(start: 19.5, text: ""), .init(start: 60, text: "chorus")])
        #expect(LRC.lines(String(repeating: "[00:01.00]a\n", count: 10_000)).count == LRC.maxLines)
    }
}
