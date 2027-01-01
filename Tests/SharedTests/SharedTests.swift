import AVFoundation
import Foundation
import Shared
import Testing
import TestSupport

@Suite struct SharedTests {
    @Test func searchIgnoresAccentsAndOkina() {
        #expect("Hōkūleʻa".folded == "HOKULE'A".folded)
        #expect("Beyoncé".folded == "beyonce")
        // Plain names take a shorter way. An accent at the end sends the same text the long way.
        let plain = String(String.UnicodeScalarView((0..<128).compactMap(Unicode.Scalar.init)))
        #expect(plain.folded + "e" == (plain + "é").folded)
    }

    @Test func oneAlbumForItsSpellings() {
        #expect(AlbumID(artist: "Hōkūleʻa", album: "Moa Nui") == AlbumID(artist: "Hokule’a", album: "moa nui"))
        #expect(AlbumID(artist: "a", album: "bc") != AlbumID(artist: "ab", album: "c"))
    }

    @Test func compilationsStayTogether() {
        var one = Track(path: "a", title: "a"), two = Track(path: "b", title: "b")
        (one.artist, two.artist, one.album, two.album) = ("X", "Y", "Hits", "Hits")
        #expect(one.albumID != two.albumID)
        (one.isCompilation, two.isCompilation) = (true, true)
        #expect(one.albumID == two.albumID)
    }

    @Test func storageStaysOutOfTheMusic() throws {
        let music = try Songs.folder(), other = try Songs.folder()
        defer { for url in [music, other] { try? FileManager.default.removeItem(at: url) } }
        #expect(throws: Storage.Fault.insideMusic) { try Storage(root: music.appending(path: "New/Deep"), neverInside: [music]) }
        #expect(throws: Storage.Fault.insideMusic) { try Storage(root: music, neverInside: [music]) }
        let link = other.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: music)
        #expect(throws: Storage.Fault.insideMusic) { try Storage(root: link.appending(path: "data"), neverInside: [music]) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: music.path).isEmpty)
    }

    @Test func storageKeepsValuesAndRefusesBadNames() throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try Storage(root: folder, neverInside: [])
        let track = Track(path: "A/b.m4a", title: "b")
        try storage.save([track], "library/tracks")
        #expect(storage.load([Track].self, "library/tracks") == [track])
        for name in ["", "../out", "a/../../out", "/etc/x", "a//b"] {
            #expect(throws: Storage.Fault.badName) { try storage.file(name) }
        }
    }

    @Test func curvesMixNeighbors() {
        let curve = SongAnalysis.Curve(step: 0.5, values: [0, 1])
        #expect(curve.value(at: 0.25) == 0.5)
        #expect(curve.value(at: -1) == 0 && curve.value(at: 9) == 0)
    }

    @Test func generatedSongsHaveTagsAndSound() async throws {
        let folder = try Songs.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appending(path: "a.m4a")
        try await Songs.m4a(at: song, tags: .init(title: "Pier 41", artist: "Okumura", cover: try Songs.cover(red: 1, green: 0, blue: 0)))
        let common = try await AVURLAsset(url: song).load(.commonMetadata)
        let title = try await AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierTitle).first?.load(.stringValue)
        #expect(title == "Pier 41")
        #expect(!AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtwork).isEmpty)
        let wave = folder.appending(path: "b.wav")
        try Songs.wav(at: wave, seconds: 0.5)
        #expect(try AVAudioFile(forReading: wave).length == 22050)
    }
}
