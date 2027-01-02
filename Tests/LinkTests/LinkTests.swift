import Foundation
@testable import Link
import Shared
import Testing

/// The rules that must never give way. iPhone/Checks/Link goes through many more.
struct LinkTests {
    private static let token = Secret.random()
    private func host(_ choices: LinkChoices = LinkChoices()) -> LinkHost {
        let phone = KnownPhone(id: UUID(), name: "Phone", key: Secret.hash(Self.token), since: Date())
        return LinkHost(name: "Mac", sharing: Names(), desk: PairingDesk(certificate: Data(count: 32), phones: [phone]) { _ in }, choices: choices)
    }
    private func ask(_ host: LinkHost, _ path: String, key: Data? = token) async -> Response {
        await host.answer(Request(method: "GET", path: path, headers: key.map { ["authorization": "Bearer " + $0.hex] } ?? [:]))
    }

    @Test func appleMusicFilesNeverLeave() async {
        for track in Names.refused {
            #expect(!LinkRules.mayServe(track))
            // `Names` traps if a file is asked for.
            #expect(await ask(host(), "/v1/song/\(track.id)").status == 404)
        }
    }
    @Test func strangersGetNothing() async {
        for key in [nil, Secret.random()] { #expect(await ask(host(), "/v1/library", key: key).status == 401) }
        #expect(await ask(host(), "/v1/library").status == 200)
    }
    /// When the words are sung goes only to a phone that is allowed in, and only if the Mac knows it.
    @Test func theTimesOfTheWords() async {
        #expect(await ask(host(), "/v1/words/\(Names.heard)").status == 200)
        #expect(await ask(host(), "/v1/words/\(Names.heard)", key: nil).status == 401)
        #expect(await ask(host(), "/v1/words/\(Names.refused[0].id)").status == 404)
        #expect(await ask(host(), "/v1/words/none").status == 404)
    }
    @Test func bothHaveToTap() async throws {
        let certificate = Data(count: 32), mine = Secret.random(), desk = PairingDesk(certificate: certificate, phones: []) { _ in }
        let begun = try await desk.begin(.init(phone: "Phone", promise: Pairing.promise(mine, certificate: certificate)), mac: "Mac")
        try await desk.open(.init(attempt: begun.attempt, random: mine))
        await desk.answer(true)
        #expect(try await desk.result(begun.attempt).token == nil)
        try await desk.confirm(.init(attempt: begun.attempt, matches: true))
        #expect(try await desk.result(begun.attempt).token != nil)
    }
}

/// Only names, without any file.
private struct Names: LinkSharing {
    static let refused = [Track(path: "a/locked.m4p", access: .protected, title: "1"), Track(path: "a/Lied.M4P", title: "2"), Track(path: "b.movpkg/data.m4a", title: "3"), Track(path: Track.streamPrefix + "1", title: "4")]
    func tracks() -> [Track] { Self.refused }
    func track(_ id: TrackID) -> Track? { Self.refused.first { $0.id == id } }
    func playlists() -> [LinkPlaylist] { [] }
    func file(of track: Track) -> (file: URL, folder: URL) { fatalError("A file was asked for") }
    func cover(_ id: CoverID, pixels: Int) -> URL? { nil }
    func lyrics(for id: TrackID) -> Lyrics? { nil }
    func words(for id: TrackID) -> Data? { id == Self.heard ? Data("[]".utf8) : nil }
    static let heard = TrackID(UUID())
    func analysis(of id: TrackID) -> SongAnalysis? { nil }
    func edit(_ edit: LinkEdit) {}
}
