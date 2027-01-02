import Foundation
import Shared
import Synchronization
import Testing
import TestSupport
@testable import AppSecurity

/// Plays the server inside the app. Nothing in these tests reaches the network.
final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable { var status = 200; var headers = ["Content-Type": "application/json"]; var body = Data("{}".utf8); var onward: String?; var error: URLError.Code? }
    /// By path, so that tests can run side by side.
    static let replies = Mutex<[String: [Reply]]>([:])
    static let seen = Mutex<[String: [(time: ContinuousClock.Instant, request: URLRequest)]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url!.path
        Self.seen.withLock { $0[path, default: []].append((.now, request)) }
        let reply = Self.replies.withLock { all -> Reply in
            guard var list = all[path], let first = list.first else { return Reply(status: 404) }
            if list.count > 1 { list.removeFirst(); all[path] = list }
            return first
        }
        if let error = reply.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.onward == nil ? reply.status : 307, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        if let onward = reply.onward {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: onward)!), redirectResponse: response)
        } else {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct NetworkGateTests {
    func gate(pause: Duration = .milliseconds(1)) -> NetworkGate { NetworkGate(protocols: [FakeServer.self], pause: pause) }
    /// A path of its own for each test.
    func serve(_ replies: FakeServer.Reply...) -> String {
        let path = "/" + UUID().uuidString
        FakeServer.replies.withLock { $0[path] = replies }
        return path
    }
    func seen(_ path: String) -> [(time: ContinuousClock.Instant, request: URLRequest)] { FakeServer.seen.withLock { $0[path] ?? [] } }

    @Test func namesCannotChangeTheAddress() throws {
        let url = try NetworkGate.address(.lrclib, path: "/api/get", query: [("artist_name", "A&B=C+D #1?/../é\n"), ("x", "https://evil.test")])
        #expect(url.absoluteString == "https://lrclib.net/api/get?artist_name=A%26B%3DC%2BD%20%231%3F%2F..%2F%C3%A9%0A&x=https%3A%2F%2Fevil.test")
        // An address from MusicKit is taken only if it leads to Apple's pictures.
        #expect(ServiceRules(.appleMusic).allows(URL(string: "https://is4-ssl.mzstatic.com/image/thumb/a/1200x1200bb.jpg")!))
        for bad in ["http://is1-ssl.mzstatic.com/a.jpg", "https://mzstatic.com.evil.test/a.jpg", "https://notmzstatic.com/a.jpg", "https://me@is1-ssl.mzstatic.com/a.jpg"] {
            #expect(!ServiceRules(.appleMusic).allows(URL(string: bad)!), "\(bad)")
        }
        for path in ["api", "//evil.test/a", "/a/../b", "/a?b=c", "@evil.test"] { #expect(throws: WebError.refused) { try NetworkGate.address(.lrclib, path: path, query: []) } }
    }

    @Test func nothingNamesThePerson() async throws {
        let path = serve(.init())
        _ = try await gate().get(.wikipedia, path: path, query: [])
        let request = try #require(seen(path).first?.request)
        #expect(request.url?.scheme == "https" && request.url?.host == "en.wikipedia.org" && request.httpMethod == "GET")
        let headers = request.allHTTPHeaderFields ?? [:]
        #expect(Set(headers.keys).isSubset(of: ["User-Agent", "Accept", "Accept-Language", "Accept-Encoding"]))
        #expect(headers["User-Agent"] == "MacMusicPlayer/1.0")
    }

    @Test func cookiesAreNotKept() async throws {
        let path = serve(.init(headers: ["Content-Type": "application/json", "Set-Cookie": "id=1; Path=/"]))
        let gate = gate()
        for _ in 0..<2 { _ = try await gate.get(.lrclib, path: path, query: []) }
        #expect(seen(path).count == 2 && seen(path).allSatisfy { $0.request.value(forHTTPHeaderField: "Cookie") == nil })
    }

    @Test(arguments: ["https://evil.test/a", "http://archive.org/a", "https://archive.org.evil.test/a", "https://evilarchive.org/a", "https://u:p@archive.org/a", "https://archive.org:8443/a", "file:///etc/passwd"])
    func repliesCannotLeadElsewhere(_ onward: String) async {
        let path = serve(.init(onward: onward))
        await #expect(throws: WebError.refused) { try await gate().get(.coverArtArchive, path: path, query: []) }
    }

    @Test func coversMayComeFromTheArchive() async throws {
        let picture = serve(.init(headers: ["Content-Type": "image/jpeg"], body: Data([1, 2, 3])))
        let path = serve(.init(onward: "https://dn1.ca.archive.org" + picture))
        #expect(try await gate().get(.coverArtArchive, path: path, query: []) == Data([1, 2, 3]))
    }

    @Test func wrongRepliesAreRefused() async {
        let page = serve(.init(headers: ["Content-Type": "text/html"]))
        await #expect(throws: WebError.unexpectedType) { try await gate().get(.lrclib, path: page, query: []) }
        let large = serve(.init(body: Data(count: 3 << 20)))
        await #expect(throws: WebError.tooLarge) { try await gate().get(.lrclib, path: large, query: []) }
        let claimed = serve(.init(headers: ["Content-Type": "application/json", "Content-Length": "999999999"]))
        await #expect(throws: WebError.tooLarge) { try await gate().get(.lrclib, path: claimed, query: []) }
        let missing = serve(.init(status: 404))
        await #expect(throws: WebError.notFound) { try await gate().get(.lrclib, path: missing, query: []) }
        let broken = serve(.init(status: 500))
        await #expect(throws: WebError.status(500)) { try await gate().get(.lrclib, path: broken, query: []) }
        let offline = serve(.init(error: .notConnectedToInternet))
        await #expect(throws: WebError.offline) { try await gate().get(.lrclib, path: offline, query: []) }
        let certificate = serve(.init(error: .serverCertificateUntrusted))
        await #expect(throws: WebError.failed) { try await gate().get(.lrclib, path: certificate, query: []) }
    }

    @Test func oneAtATimeWithAPause() async throws {
        let path = serve(.init())
        let gate = gate(pause: .milliseconds(60))
        try await withThrowingTaskGroup { group in
            for _ in 0..<4 { group.addTask { _ = try await gate.get(.musicBrainz, path: path, query: []) } }
            try await group.waitForAll()
        }
        let times = seen(path).map(\.time)
        #expect(times.count == 4 && zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= .milliseconds(60) })
    }

    @Test func theRealPausesAreWhatTheServicesAsk() {
        #expect(ServiceRules(.musicBrainz).pause >= .seconds(1))
        #expect(ServiceRules(.lrclib).pause >= .milliseconds(200))
    }

    @Test func waitsWhenAsked() async throws {
        let path = serve(.init(status: 503, headers: ["Retry-After": "1"]), .init())
        _ = try await gate().get(.lrclib, path: path, query: [])
        let times = seen(path).map(\.time)
        #expect(times.count == 2 && times[1] - times[0] >= .seconds(1))
        // A long pause is obeyed, not sat out.
        let long = serve(.init(status: 429, headers: ["Retry-After": "3600"]), .init())
        let blocked = gate()
        await #expect(throws: WebError.busy) { try await blocked.get(.lrclib, path: long, query: []) }
        await #expect(throws: WebError.busy) { try await blocked.get(.lrclib, path: path, query: []) }
        #expect(seen(long).count == 1 && seen(path).count == 2)
    }

    @Test func stoppingStops() async {
        let path = serve(.init())
        let gate = gate(pause: .seconds(5))
        _ = try? await gate.get(.lrclib, path: path, query: [])
        let task = Task { try await gate.get(.lrclib, path: path, query: []) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(seen(path).count == 1)
    }
}

/// Bookmarks without the system: the data is the path.
final class FakeBookmarks: Bookmarking {
    struct State { var moved: [String: String] = [:]; var away = false; var open = 0 }
    let state = Mutex(State())
    func bookmark(for url: URL) throws -> Data { Data(url.path.utf8) }
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        let path = String(decoding: bookmark, as: UTF8.self)
        return try state.withLock { state in
            if state.away { throw CocoaError(.fileNoSuchFile) }
            return (URL(filePath: state.moved[path] ?? path), state.moved[path] != nil)
        }
    }
    func start(_ url: URL) -> Bool { state.withLock { $0.open += 1 }; return true }
    func stop(_ url: URL) { state.withLock { $0.open -= 1 } }
}

@Suite struct MusicFolderTests {
    let music: URL, storage: Storage, bookmarks = FakeBookmarks()
    init() throws {
        music = try Songs.folder()
        storage = try Storage(root: Songs.folder(), neverInside: [music])
    }

    @Test func survivesARestart() throws {
        let folder = MusicFolder(storage: storage, bookmarks: bookmarks)
        #expect(folder.status == .notChosen)
        try folder.choose(music)
        #expect(folder.status == .ready(music))
        guard case .ready(let url) = MusicFolder(storage: storage, bookmarks: bookmarks).status else { Issue.record("not ready"); return }
        #expect(url.path == music.path)
        try folder.forget()
        #expect(MusicFolder(storage: storage, bookmarks: bookmarks).status == .notChosen)
    }

    @Test func waitsForADisk() throws {
        try MusicFolder(storage: storage, bookmarks: bookmarks).choose(music)
        bookmarks.state.withLock { $0.away = true }
        let folder = MusicFolder(storage: storage, bookmarks: bookmarks)
        guard case .away(let url) = folder.status else { Issue.record("not away"); return }
        #expect(url.path == music.path)
        #expect(throws: SourceError.noFolder) { try folder.address(of: Track(path: "a.wav", title: "a")) }
        bookmarks.state.withLock { $0.away = false }
        folder.retry()
        guard case .ready = folder.status else { Issue.record("not ready"); return }
    }

    @Test func followsAMovedFolder() throws {
        try MusicFolder(storage: storage, bookmarks: bookmarks).choose(music)
        let new = try Songs.folder()
        bookmarks.state.withLock { $0.moved[music.path] = new.path }
        guard case .ready(let url) = MusicFolder(storage: storage, bookmarks: bookmarks).status else { Issue.record("not ready"); return }
        #expect(url.path == new.path)
    }

    @Test func accessIsGivenBack() throws {
        let folder = MusicFolder(storage: storage, bookmarks: bookmarks)
        try folder.choose(music)
        try folder.choose(Songs.folder())
        #expect(bookmarks.state.withLock { $0.open } == 1)
        try folder.forget()
        #expect(bookmarks.state.withLock { $0.open } == 0)
    }

    @Test func addressesStayInTheFolder() throws {
        let folder = MusicFolder(storage: storage, bookmarks: bookmarks)
        try folder.choose(music)
        try Songs.wav(at: music.appending(path: "a.wav"))
        let outside = try Songs.folder().appending(path: "b.wav")
        try Songs.wav(at: outside)
        try FileManager.default.createSymbolicLink(at: music.appending(path: "link.wav"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: music.appending(path: "folder"), withDestinationURL: outside.deletingLastPathComponent())
        #expect(try folder.address(of: Track(path: "a.wav", title: "a")).lastPathComponent == "a.wav")
        for path in ["link.wav", "folder/b.wav", "../\(outside.deletingLastPathComponent().lastPathComponent)/b.wav", "gone.wav", ""] {
            #expect(throws: SourceError.missing(path)) { try folder.address(of: Track(path: path, title: "a")) }
        }
        // Stand-ins for Apple Music downloads, which the system's own player opens.
        try Data([1]).write(to: music.appending(path: "b.m4p"))
        try FileManager.default.createDirectory(at: music.appending(path: "c.movpkg"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: music.appending(path: "d.movpkg"), withDestinationURL: outside.deletingLastPathComponent())
        for path in ["b.m4p", "c.movpkg"] { #expect(try folder.address(of: Track(path: path, access: .protected, title: "b")).lastPathComponent == path) }
        for path in ["c.movpkg", "d.movpkg", "gone.m4p"] {
            #expect(throws: SourceError.missing(path)) { try folder.address(of: Track(path: path, access: path == "c.movpkg" ? .open : .protected, title: "c")) }
        }
        #expect(throws: SourceError.unsupported) { try folder.address(of: Track(path: "a.wav", access: .unsupported, title: "a")) }
    }
}

@Suite struct PermissionTests {
    /// A new permission has to be added here on purpose.
    @Test func theAppAsksForNoMore() throws {
        let root = URL(filePath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "Config/SingBing.entitlements"))
        let granted = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Bool])
        #expect(granted == ["com.apple.security.app-sandbox": true, "com.apple.security.files.user-selected.read-only": true,
                            "com.apple.security.files.bookmarks.app-scope": true, "com.apple.security.network.client": true, "com.apple.security.network.server": true])
    }
}
