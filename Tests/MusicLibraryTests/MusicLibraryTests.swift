import Foundation
import Shared
import Testing
import TestSupport
@testable import MusicLibrary

/// A generated music folder and a library beside it, both removed at the end.
final class Place {
    let base: URL, music: URL
    let storage: Storage
    let library: Library

    init() async throws {
        base = try Songs.folder()
        music = base.appending(path: "Songs")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        storage = try Storage(root: base.appending(path: "Own"), neverInside: [music])
        library = try Library(storage: storage)
        try await library.use(folder: music)
    }
    deinit { try? FileManager.default.removeItem(at: base) }

    func url(_ path: String) throws -> URL {
        let url = music.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }
    func m4a(_ path: String, _ tags: Songs.Tags, seconds: Double = 0.3) async throws { try await Songs.m4a(at: url(path), tags: tags, seconds: seconds) }
    func wav(_ path: String, seconds: Double = 0.3) throws { try Songs.wav(at: url(path), seconds: seconds) }
    func write(_ path: String, _ data: Data = Data("x".utf8)) throws { try data.write(to: url(path)) }
    func rename(_ old: String, _ new: String) throws { try FileManager.default.moveItem(at: url(old), to: url(new)) }

    /// Every file with its size and date, to prove that nothing was touched.
    func state() throws -> [String: String] {
        var out: [String: String] = [:]
        for case let file as URL in FileManager.default.enumerator(at: music, includingPropertiesForKeys: nil)! {
            let facts = try FileManager.default.attributesOfItem(atPath: file.path)
            out[file.path] = "\(facts[.size]!) \(facts[.modificationDate]!)"
        }
        return out
    }
}

/// An MP3 of silence with an ID3v2.4 tag.
private func mp3(_ frames: [(String, [UInt8])]) -> Data {
    func size(_ n: Int) -> [UInt8] { [UInt8(n >> 21 & 127), UInt8(n >> 14 & 127), UInt8(n >> 7 & 127), UInt8(n & 127)] }
    var body = Data()
    for (name, content) in frames { body.append(contentsOf: Array(name.utf8) + size(content.count) + [0, 0] + content) }
    var out = Data("ID3".utf8)
    out.append(contentsOf: [4, 0, 0] + size(body.count))
    out.append(body)
    for _ in 0..<40 { out += Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413) }
    return out
}
private func words(_ text: String) -> [UInt8] { [3] + Array(text.utf8) }

@Suite struct FoldingTests {
    @Test(arguments: [("Moa Nui", "moa nu"), ("ʻŌiwi", "oiwi"), ("`Ulupalakua", "ʻulu"), ("Dvořák", "dvorak"), ("AB/CD", "abcd"), ("AB/CD", "ab cd"),
                      ("She's So Tall", "shes"), ("Straße", "strasse"), ("Mötley Bläue", "motley blaue"), ("Kahōʻāliʻi", "kahoalii")])
    func finds(text: String, typed: String) {
        let index = Folding.indexed(text).split(separator: " ")
        #expect(Folding.words(typed).allSatisfy { w in index.contains { $0.hasPrefix(w) } })
    }

    @Test func sortsWithoutArticleAndByNumber() {
        let names = ["The Beams", "Abra", "10 Ft. Tall Trees", "2BIRDS", "9 Lives", "Zoo"]
        #expect(names.sorted { Folding.sortKey($0) < Folding.sortKey($1) } == ["9 Lives", "10 Ft. Tall Trees", "2BIRDS", "Abra", "The Beams", "Zoo"])
        #expect(Folding.section(ofSortKey: Folding.sortKey("The Beams")) == "B")
        #expect(Folding.section(ofSortKey: Folding.sortKey("10 Ft.")) == "#")
    }

    @Test func queriesCantBreakTheSearch() {
        #expect(Folding.query("  \"*( ") == nil)
        #expect(Folding.query("a\" OR b") == "\"a\"* \"or\"* \"b\"*")
    }
}

@Suite struct TagTests {
    private func filled(_ path: String, _ tags: Tags = Tags()) -> Tags { var t = tags; TagReader.fill(&t, from: path); return t }

    @Test func readsThePlaceOfAFile() {
        let t = filled("Some/Dolores Vane/For Now/03 Higher Than the Roofs.wav")
        #expect((t.artist, t.album, t.title, t.number) == ("Dolores Vane", "For Now", "Higher Than the Roofs", 3))
        let d = filled("Media.localized/Music/Okumuras/Hits/2-07 Harbor.mp3")
        #expect((d.disc, d.number, d.title) == (2, 7, "Harbor"))
        let loose = filled("Random/99 Lanterns.mp3")
        #expect((loose.artist, loose.album, loose.title, loose.number) == (nil, nil, "99 Lanterns", nil))
        #expect(filled("Media.localized/Music/a.mp3").artist == nil)
        #expect(filled("Music/Compilations/Hits/01 a.m4a").compilation == true)
    }

    @Test func downloadsGetTheirArticleBack() {
        var t = Tags()
        (t.titleSort, t.artistSort, t.albumSort) = ("Harbor (feat. A. Quill)", "Lanterns", "Best: Of")
        let named = filled("Apple Music/The Lanterns/Best_ Of/24 The Harbor (feat. A. Quill).m4p", t)
        #expect((named.title, named.artist, named.album, named.number) == ("The Harbor (feat. A. Quill)", "The Lanterns", "Best: Of", 24))
    }

    @Test func readsTheMusicAppsFileNames() {
        let names = ["Ain_t Plain": "Ain't Plain", "Hits_ Earl Tibbs": "Hits: Earl Tibbs", "Tomas Reed Jr_": "Tomas Reed Jr.", "_..But": "...But",
                     "20_20": "20_20", "12_ Mix": "12_ Mix", "take_one": "take_one"]
        for (name, title) in names { #expect(TagReader.unescaped(name) == title) }
    }

    @Test func understandsGenreNumbers() {
        #expect(Genres.readable("(17)") == "Rock" && Genres.readable("16") == "Reggae" && Genres.readable("(4)Disco") == "Disco")
        #expect(Genres.readable("Hawaiian") == "Hawaiian" && Genres.apple(6) == "Country" && Genres.readable("250") == nil)
        #expect(Genres.mp4(18) == "Rock" && Genres.mp4(.min) == nil && Genres.mp4(0) == nil && Genres.mp4(.max) == nil)
    }

    @Test func readsID3() async throws {
        let place = try await Place()
        let picture = try Songs.cover(red: 0, green: 0, blue: 1)
        try place.write("X/Y/song.mp3", mp3([
            ("TIT2", words("Kaimana Hila")), ("TPE1", words("Hapa")), ("TALB", words("Namahana")), ("TPE2", words("Hapa")), ("TCON", words("(16)")),
            ("TRCK", words("4/11")), ("TPOS", words("2/2")), ("TDRC", words("1997-05-01")), ("TCOM", words("Ann Lee/Bo Kim")), ("TBPM", words("96")),
            ("TXXX", words("replaygain_track_gain\0-6.50 dB")), ("TXXX", words("MusicBrainz Album Id\0B84EE12A-09EF-421B-82DE-0441A926375B")),
            ("USLT", [3] + Array("eng".utf8) + [0] + Array("[00:01.50]One\n[00:03.00]Two".utf8)),
            ("APIC", [3] + Array("image/png".utf8) + [0, 3, 0] + picture),
        ]))
        try await place.library.scan()
        let song = try #require(try await place.library.tracks().first)
        #expect((song.title, song.artist, song.album, song.albumArtist, song.genre) == ("Kaimana Hila", "Hapa", "Namahana", "Hapa", "Reggae"))
        #expect(song.number == 4 && song.disc == 2 && song.year == 1997 && song.taggedTempo == 96 && song.format == "MP3" && song.access == .open)
        #expect(song.cover != nil && song.sampleRate == 44100 && song.seconds > 0.5)
        let details = try #require(try await place.library.details(of: song.id))
        #expect(song.gain == -6.5 && details.releaseMBID == "b84ee12a-09ef-421b-82de-0441a926375b")
        #expect(try await place.library.lyrics(for: song.id) == Lyrics(lines: [.init(start: 1.5, text: "One"), .init(start: 3, text: "Two")], source: "File"))
        #expect(try await place.library.composers().map(\.name) == ["Ann Lee", "Bo Kim"])
    }
}

@Suite struct CatalogTests {
    private func source(_ id: Int64, _ path: String, seconds: Double = 200, access: Track.Access = .open, _ change: (inout Tags) -> Void = { _ in }) -> Source {
        var tags = Tags()
        change(&tags)
        TagReader.fill(&tags, from: path)
        return Source(id: id, path: path, access: access, seconds: seconds, size: 1, added: .now, tags: tags)
    }

    @Test func twoFormatsAreOneAlbum() {
        let c = Catalog([source(1, "G/Moa Nui/01 Aloha.aif"), source(2, "G/Moa Nui (AAC)/01 Aloha.m4a", seconds: 200.05) { $0.album = "Moa Nui"; $0.artist = "G"; $0.genre = "Hawaiian" }])
        #expect(c.albums.count == 1 && c.albums[0].tracks == 1)
        #expect(c.songs[1].copyOf == 1 && c.songs[0].copyOf == nil)
        #expect(c.songs[0].tags.genre == "Hawaiian", "The untagged file borrows from its copy")
    }

    @Test func aPlayableFileWinsOverAProtectedOne() {
        let c = Catalog([source(1, "A/B/01 x.movpkg", access: .protected), source(2, "A/B/01 x.mp3")])
        #expect(c.songs.first { $0.copyOf == nil }?.source.id == 2)
    }

    @Test func theDownloadThatMayOpenIsShown() {
        let c = Catalog([source(1, "A/B/01 x.movpkg", access: .protected), source(2, "A/B/01 x 1.movpkg", access: .protected), source(3, "A/B/01 x.m4p", access: .protected)])
        #expect(c.songs.map(\.copyOf) == [3, 3, nil])
    }

    @Test func differentSongsWithOneNameStay() {
        let c = Catalog([source(1, "A/B/01 Intro.mp3"), source(2, "A/B/09 Intro.mp3"), source(3, "A/B/03 Live.mp3", seconds: 100), source(4, "A/B/Live.mp3", seconds: 300)])
        #expect(c.songs.allSatisfy { $0.copyOf == nil })
    }

    @Test func secondDownloadsAreCopies() {
        let c = Catalog([source(1, "Z/F/02 It Is 1.movpkg", access: .protected), source(2, "Z/F/02 It Is 2.movpkg", access: .protected),
                         source(3, "Z/F/03 Part 1.mp3"), source(4, "Z/F/04 Part 2.mp3")])
        #expect(c.songs.map(\.copyOf) == [nil, 1, nil, nil])
        #expect(c.songs.map(\.tags.title).first == "It Is" && c.songs[2].tags.title == "Part 1")
    }

    @Test func foldersTakeTheSpellingOfTheTags() {
        let c = Catalog([source(1, "AB-CD/Black/01 a.mp3") { $0.artist = "AB/CD" }, source(2, "AB_CD/Black/02 b.movpkg", access: .protected),
                         source(3, "Compilations/Black/03 c.movpkg", access: .protected), source(4, "G/Moa (AAC)/01 d.m4a") { $0.album = "Moa (AAC)" }])
        #expect(c.albums.map { "\($0.artist): \($0.title) \($0.tracks)" }.sorted() == ["AB/CD: Black 3", "G: Moa 1"])
    }

    @Test func discsAreOneAlbum() {
        let c = Catalog([source(1, "A/Lanternland [Disc 1]/01 x.mp3"), source(2, "A/Lanternland [Disc 2]/01 y.mp3"), source(3, "A/Lanternland (CD 3)/01 z.mp3")])
        #expect(c.albums.map(\.title) == ["Lanternland"] && c.songs.map(\.tags.disc) == [1, 2, 3])
    }

    @Test func guestsDontSplitAnAlbumAndMixturesAreVarious() {
        let guests = Catalog([source(1, "k/B/1.mp3") { $0.artist = "Kane" }, source(2, "k/B/2.mp3") { $0.artist = "Kane feat. Ann" }, source(3, "k/B/3.mp3") { $0.artist = "Kane (ft. Bo)" }])
        #expect(guests.albums.map(\.artist) == ["Kane"])
        let mixed = Catalog([source(1, "m/B/1.mp3") { $0.artist = "P" }, source(2, "m/B/2.mp3") { $0.artist = "Q" }, source(3, "m/B/3.mp3") { $0.artist = "R" }])
        #expect(mixed.albums.map(\.artist) == ["Various Artists"])
    }
}

@Suite struct LibraryTests {
    @Test func listsBrowsesAndSearches() async throws {
        let place = try await Place()
        try await place.m4a("a/1.m4a", .init(title: "Pua ʻŌlena", artist: "Kahu", album: "Lei", genre: "Hawaiian", number: 2))
        try await place.m4a("a/2.m4a", .init(title: "Aloha ʻOe", artist: "Kahu", album: "Lei", genre: "Hawaiian", number: 1))
        try await place.m4a("b/1.m4a", .init(title: "Zoo", artist: "The Band", album: "Cages", genre: "Rock", number: 1))
        let before = try place.state()
        let summary = try await place.library.scan()
        #expect(summary.added == 3)
        #expect(try place.state() == before, "The music folder is as it was")

        let library = place.library
        #expect(try await library.tracks().map(\.title) == ["Aloha ʻOe", "Pua ʻŌlena", "Zoo"])
        #expect(try await library.albums().map(\.title) == ["Cages", "Lei"])
        #expect(try await library.artists().map(\.name) == ["The Band", "Kahu"])
        #expect(try await library.genres().map(\.trackCount) == [2, 1])
        let lei = try #require(try await library.albums(TrackFilter(genre: "hawaiian")).first)
        #expect(try await library.tracks(TrackFilter(album: lei.id)).map(\.number) == [1, 2])
        #expect(try await library.tracks(TrackFilter(album: lei.id)).allSatisfy { $0.albumID == lei.id }, "Shared's album id agrees")
        #expect(try await library.album(lei.id) == lei)

        let hit = try await library.search("olena")
        #expect(hit.tracks.map(\.title) == ["Pua ʻŌlena"])
        #expect(try await library.search("kahu lei").albums.map(\.title) == ["Lei"])
        #expect(try await library.search("band").artists.map(\.name) == ["The Band"])
        #expect(try await library.search("ʻ").isEmpty)
        for sort in TrackSort.allCases { #expect(try await library.tracks(sort: sort, descending: true).count == 3) }
        for sort in AlbumSort.allCases { #expect(try await library.albums(sort: sort).count == 2) }
    }

    @Test func leavesOutWhatIsNoMusic() async throws {
        let place = try await Place()
        for path in ["Logic Pro Library.bundle/Loops/a.wav", "Audio Music Apps/b.wav", "Project/Takes/c.wav", ".hidden/d.wav", "Demo.logicx/Media/e.wav", "Keep/f.wav"] { try place.wav(path) }
        try place.write("Project/show.sesx")
        try await place.library.scan()
        #expect(try await place.library.tracks().map(\.path) == ["Keep/f.wav"])
        // Also when only the folder inside is looked at.
        try await place.library.scan(folders: ["Project/Takes", "Logic Pro Library.bundle/Loops"])
        #expect(try await place.library.tracks().count == 1)
    }

    @Test func protectedAndUndecodableSongsAreListed() async throws {
        let place = try await Place()
        try place.write("A/B/01 One.m4p")
        try place.write("A/B/02 Two.movpkg/0-1/list.m3u8", Data("#EXTM3U\n#EXTINF:14.5,\nx\n#EXTINF:5.5,\nx\n".utf8))
        try place.write("A/B/03 Three.wma")
        try place.write("A/B/04 Broken.mp3")
        try await place.library.scan()
        let songs = try await place.library.tracks()
        #expect(Dictionary(uniqueKeysWithValues: songs.map { ($0.title, $0.access) }) == ["One": .protected, "Two": .protected, "Three": .unsupported, "Broken": .unsupported])
        #expect(songs.first { $0.title == "Two" }?.seconds == 20)
        #expect(try await place.library.albums().first?.openCount == 0)
        #expect(try await place.library.tracks(TrackFilter(access: .protected)).count == 2)
    }

    @Test func songsKeepTheirIdentity() async throws {
        let place = try await Place(), library = place.library
        try place.wav("A/B/01 x.wav")
        try place.wav("A/B/02 y.wav", seconds: 0.4)
        try await library.scan()
        #expect(try await library.scan().unchanged == 2)
        let x = try #require(try await library.tracks().first)
        try await library.recordPlay(x.id)
        try await library.setFavorite([x.id], true)

        try place.rename("A/B/01 x.wav", "A/C/05 z.wav")
        let moved = try await library.scan()
        #expect(moved.moved == 1 && moved.added == 0 && moved.missing == 0 && moved.changed == 0)
        let after = try #require(try await library.tracks(ids: [x.id]).first)
        #expect(after.path == "A/C/05 z.wav" && after.title == "z" && after.album == "C")
        #expect(try await library.details(of: x.id)?.plays == 1)
        #expect(try await library.tracks(TrackFilter(favoritesOnly: true)).map(\.id) == [x.id])

        // Gone for a while, such as during a tidy-up, and back with everything.
        let away = place.base.appending(path: "away.wav")
        try FileManager.default.moveItem(at: place.url("A/C/05 z.wav"), to: away)
        #expect(try await library.scan().missing == 1)
        #expect(try await library.tracks().count == 1)
        try FileManager.default.moveItem(at: away, to: place.url("A/C/05 z.wav"))
        try await library.scan()
        #expect(try await library.details(of: x.id)?.isFavorite == true)
    }

    @Test func aMissingFolderEmptiesNothing() async throws {
        let place = try await Place()
        try place.wav("A/B/01 x.wav")
        try await place.library.scan()
        let away = place.base.appending(path: "Elsewhere")
        try FileManager.default.moveItem(at: place.music, to: away)
        await #expect(throws: LibraryError.folderUnavailable) { try await place.library.scan() }
        #expect(try await place.library.tracks().count == 1)
        try FileManager.default.moveItem(at: away, to: place.music)

        let locked = try place.url("A/B")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let summary = try await place.library.scan()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        #expect(summary.unreadable == ["A/B"] && summary.missing == 0)
        #expect(try await place.library.tracks().count == 1)
    }

    @Test func correctionsStayOutOfTheFile() async throws {
        let place = try await Place(), library = place.library
        try await place.m4a("A/B/1.m4a", .init(title: "Tagged", artist: "Someone", album: "B"))
        try place.wav("A/B/02 guess.wav")
        try await library.scan()
        let before = try place.state()
        let tagged = try #require(try await library.search("tagged").tracks.first), guessed = try #require(try await library.search("guess").tracks.first)
        var found = Correction(origin: .service)
        (found.title, found.genre) = ("Found", "Folk")
        try await library.correct([tagged.id: found, guessed.id: found])
        #expect(try await library.tracks(ids: [tagged.id, guessed.id]).map(\.title) == ["Tagged", "Found"])
        #expect(try await library.genres().map(\.trackCount) == [2])

        var mine = Correction(origin: .person)
        mine.title = "Mine"
        try await library.correct([tagged.id: mine])
        #expect(try await library.search("mine").tracks.map(\.id) == [tagged.id])
        try await library.removeCorrections(of: [tagged.id], by: .person)
        #expect(try await library.tracks(ids: [tagged.id]).first?.title == "Tagged")
        #expect(try place.state() == before)
    }

    @Test func coversAreKeptOnce() async throws {
        let place = try await Place()
        let red = try Songs.cover(red: 1, green: 0, blue: 0, side: 600)
        try await place.m4a("A/B/1.m4a", .init(title: "a", artist: "A", album: "B", cover: red))
        try await place.m4a("A/B/2.m4a", .init(title: "b", artist: "A", album: "B", cover: red))
        try place.wav("C/D/01 c.wav")
        try place.write("C/D/cover.jpg", try Songs.cover(red: 0, green: 1, blue: 0))
        try place.write("C/E/01 broken.wav")
        try place.write("C/E/cover.jpg", Data(count: 500))
        try await place.library.scan()
        let songs = try await place.library.tracks()
        #expect(Set(songs.filter { $0.albumArtist == "A" }.map(\.cover)).count == 1)
        #expect(songs.first { $0.title == "c" }?.cover != nil && songs.first { $0.title == "broken" }?.cover == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.storage.root.appending(path: "covers").path).count == 2)
        let id = try #require(songs.first { $0.title == "a" }?.cover), covers = place.library.covers
        async let one = covers.file(id, .row), two = covers.file(id, .row)
        #expect(await one != nil)
        #expect(await one == two)
        #expect(await covers.file(CoverID("../../x"), .row) == nil)
    }

    @Test func hostileFilesAreHarmless() async throws {
        let place = try await Place(), library = place.library
        try place.write("X/Y/01 a.mp3", mp3([("TIT2", words("Good\u{202E}evil\u{07}\nname")), ("TPE1", words("../../etc")), ("TBPM", words("99999999999999999999")), ("TRCK", words("-1/0")),
                                            ("TXXX", words("replaygain_track_gain\01000000000 dB")), ("TALB", words(String(repeating: "x", count: 5000))), ("APIC", [3] + Array("image/svg+xml".utf8) + [0, 3, 0] + Array("<svg onload='x'/>".utf8))]))
        try place.write("X/Z/01 b.movpkg/l.m3u8", Data("#EXTINF:inf,\n#EXTINF:nan,\n#EXTINF:-3,\n#EXTINF:2.5,\n".utf8))
        let outside = place.base.appending(path: "outside.wav")
        try Songs.wav(at: outside, seconds: 0.1)
        try FileManager.default.createSymbolicLink(at: place.url("X/Y/02 link.wav"), withDestinationURL: outside)
        let sealed = try place.url("X/Y/03 sealed.wav")
        try Songs.wav(at: sealed, seconds: 0.1)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: sealed.path)
        let first = try await library.scan()
        #expect(first.added == 2 && first.unreadable == ["X/Y/03 sealed.wav"])
        let song = try #require(try await library.tracks(TrackFilter(access: .open)).first)
        #expect(song.title == "Goodevil name" && song.artist == "../../etc" && song.album.count == 500 && song.cover == nil && song.taggedTempo == nil)
        #expect(song.gain == nil)
        #expect(try await library.tracks(TrackFilter(access: .protected)).first?.seconds == 2.5)
        // Once it can be read, it joins.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sealed.path)
        #expect(try await library.scan().added == 1)
    }

    @Test func itsOwnFilesNeverGoIntoTheMusic() async throws {
        let base = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = try Library(storage: Storage(root: base.appending(path: "Own"), neverInside: []))
        await #expect(throws: LibraryError.insideMusic) { try await library.use(folder: base) }
    }

    @Test(.timeLimit(.minutes(1))) func noticesNewSongs() async throws {
        let place = try await Place()
        try await place.library.scan()
        try await place.library.startWatching()
        let changes = await place.library.changes()
        try place.wav("New/Album/01 fresh.wav")
        for await change in changes where change == .updated { break }
        #expect(try await place.library.tracks().map(\.title) == ["fresh"])
    }

    @Test func onlyMusicWakesTheWatcher() {
        func look(_ path: String, _ isFolder: Bool = false) -> String? { FolderWatcher.folder(toRead: "/m/" + path, root: "/m", isFolder: isFolder) }
        #expect(look("A/B/1.mp3") == "A/B" && look("A/B", true) == "A/B" && look("A/x.movpkg/0/1.frag") == "A")
        #expect(look("Lib.musiclibrary/Library.musicdb") == nil && look("A/.DS_Store") == nil && look("A/notes.txt") == nil)
        #expect(FolderWatcher.outermost(["A", "A/B", "C/D"]) == ["A", "C/D"])
    }
}
