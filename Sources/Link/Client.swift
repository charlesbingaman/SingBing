import CryptoKit
import Foundation
import Network
import Security
import Shared

/// A Mac that this phone may ask. The key belongs in the keychain.
public struct KnownMac: Codable, Sendable, Equatable {
    public var name: String
    /// Its certificate's fingerprint. Another one is another Mac, whatever it calls itself.
    public var fingerprint: Data
    var key: Data
}

/// Believes one certificate. Before pairing it takes note of the first one it sees and then keeps to that.
final class Pin: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var known: Data?
    init(_ known: Data?) { self.known = known }
    var fingerprint: Data? { lock.withLock { known } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust,
              let first = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else { return (.cancelAuthenticationChallenge, nil) }
        let seen = Data(SHA256.hash(data: SecCertificateCopyData(first) as Data))
        let fits = lock.withLock { if known == nil { known = seen }; return known == seen }
        return fits ? (.useCredential, URLCredential(trust: trust)) : (.cancelAuthenticationChallenge, nil)
    }
    /// The Mac never sends the phone anywhere else, so neither the key nor a request follows such an answer.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}

public enum LinkError: Error, Equatable { case unreachable, refused, busy, timedOut, notPaired, damaged, status(Int) }

private func makeSession(_ pin: Pin) -> URLSession {
    let settings = URLSessionConfiguration.ephemeral
    settings.tlsMinimumSupportedProtocolVersion = .TLSv13
    (settings.httpCookieStorage, settings.urlCache, settings.urlCredentialStorage) = (nil, nil, nil)
    settings.allowsCellularAccess = false
    settings.timeoutIntervalForRequest = 10
    settings.httpMaximumConnectionsPerHost = 4
    return URLSession(configuration: settings, delegate: pin, delegateQueue: nil)
}

private func ask(_ session: URLSession, _ url: URL, method: String = "GET", key: Data? = nil, headers: [String: String] = [:], body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
    var request = URLRequest(url: url)
    (request.httpMethod, request.httpBody) = (method, body)
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    if let key { request.setValue("Bearer " + key.hex, forHTTPHeaderField: "Authorization") }
    let data: Data, answer: URLResponse
    do { (data, answer) = try await session.data(for: request) } catch { throw Task.isCancelled ? CancellationError() : LinkError.unreachable }
    guard let answer = answer as? HTTPURLResponse else { throw LinkError.damaged }
    return (data, answer)
}

/// The phone's side of pairing, for one Mac and one try.
public actor PairingTry {
    private let base: URL, pin = Pin(nil), session: URLSession, phone: String
    private var attempt: Data?, macName = ""

    public init(_ mac: URL, phone: String) {
        (base, self.phone) = (mac, phone)
        session = makeSession(pin)
    }
    deinit { session.invalidateAndCancel() }

    private func post(_ step: String, _ value: some Encodable & Sendable) async throws -> Data {
        let (data, answer) = try await ask(session, base.appending(path: "v1/pair/" + step), method: "POST", body: JSONEncoder().encode(value))
        switch answer.statusCode {
        case 200, 204: return data
        case 409, 429: throw LinkError.busy
        default: throw LinkError.refused
        }
    }

    /// The six digits for this screen. The Mac shows its own.
    public func begin() async throws -> String {
        // The promise holds the certificate, and that is known only once somebody has answered.
        _ = try await ask(session, base.appending(path: "v1/hello"))
        guard let certificate = pin.fingerprint else { throw LinkError.damaged }
        let mine = Secret.random()
        let answer = try JSONDecoder().decode(Pairing.Begun.self, from: try await post("begin", Pairing.Begin(phone: phone, promise: Pairing.promise(mine, certificate: certificate))))
        (attempt, macName) = (answer.attempt, answer.mac)
        _ = try await post("open", Pairing.Open(attempt: answer.attempt, random: mine))
        return Pairing.digits(phone: mine, mac: answer.random, certificate: certificate)
    }

    /// Somebody tapped "They don't match".
    public func refuse() async { if let attempt { _ = try? await post("confirm", Pairing.Confirm(attempt: attempt, matches: false)) } }

    /// Somebody tapped "The numbers match". Waits until the Mac's side is tapped too.
    public func confirm() async throws -> KnownMac {
        guard let attempt, let certificate = pin.fingerprint else { throw LinkError.notPaired }
        _ = try await post("confirm", Pairing.Confirm(attempt: attempt, matches: true))
        let ends = ContinuousClock.now + .seconds(PairingDesk.lasts)
        while ContinuousClock.now < ends {
            let result = try JSONDecoder().decode(Pairing.Result.self, from: try await post("result", attempt))
            switch result.state {
            case .allowed:
                guard let key = result.token, key.count == 32 else { throw LinkError.damaged }
                return KnownMac(name: macName, fingerprint: certificate, key: key)
            case .refused: throw LinkError.refused
            case .waiting: try await Task.sleep(for: .milliseconds(500))
            }
        }
        throw LinkError.timedOut
    }
}

/// Asks a Mac that is known. The address may change, the certificate may not.
public final class LinkClient: Sendable {
    private let base: URL, mac: KnownMac, web: URLSession

    public init(_ address: URL, _ mac: KnownMac) {
        (base, self.mac) = (address, mac)
        web = makeSession(Pin(mac.fingerprint))
    }
    deinit { web.invalidateAndCancel() }

    private func get(_ path: String, _ headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        let (data, answer) = try await ask(web, base.appending(path: "v1/" + path), key: mac.key, headers: headers)
        switch answer.statusCode {
        case 200, 304: return (data, answer)
        case 401: throw LinkError.notPaired
        default: throw LinkError.status(answer.statusCode)
        }
    }

    /// Nil if nothing has changed since `mark`.
    public func library(since mark: String?) async throws -> (library: LinkLibrary, mark: String)? {
        let (data, answer) = try await get("library", mark.map { ["If-None-Match": $0] } ?? [:])
        if answer.statusCode == 304 { return nil }
        guard let library = try? JSONDecoder().decode(LinkLibrary.self, from: data) else { throw LinkError.damaged }
        return (library, answer.value(forHTTPHeaderField: "ETag") ?? "")
    }
    public func cover(_ id: CoverID, pixels: Int) async throws -> Data { try await get("cover/\(id.value)/\(pixels)").0 }
    public func lyrics(for id: TrackID) async throws -> Lyrics { try JSONDecoder().decode(Lyrics.self, from: try await get("lyrics/\(id)").0) }
    /// When each word is sung, as the Mac heard it. Throws if it hasn't listened to this song.
    public func words(for id: TrackID) async throws -> Data { try await get("words/\(id)").0 }
    public func analysis(of id: TrackID) async throws -> SongAnalysis { try JSONDecoder().decode(SongAnalysis.self, from: try await get("analysis/\(id)").0) }

    public func edit(_ edit: LinkEdit) async throws {
        let (_, answer) = try await ask(web, base.appending(path: "v1/playlists"), method: "POST", key: mac.key, body: JSONEncoder().encode(edit))
        guard answer.statusCode == 204 else { throw answer.statusCode == 401 ? LinkError.notPaired : .status(answer.statusCode) }
    }

    /// The whole file, as it is on the Mac. It appears at `target` only when all of it is there.
    public func song(_ id: TrackID, to target: URL) async throws {
        var request = URLRequest(url: base.appending(path: "v1/song/\(id)"))
        request.setValue("Bearer " + mac.key.hex, forHTTPHeaderField: "Authorization")
        let file: URL, answer: URLResponse
        do { (file, answer) = try await web.download(for: request) } catch { throw Task.isCancelled ? CancellationError() : LinkError.unreachable }
        defer { try? FileManager.default.removeItem(at: file) }
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw status == 401 ? LinkError.notPaired : .status(status) }
        let got = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        guard got > 0, got == answer.expectedContentLength else { throw LinkError.damaged }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: file, to: target)
    }
}

/// Macs nearby that share their library, while somebody listens.
public enum LinkBrowser {
    public struct Mac: Identifiable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        let endpoint: NWEndpoint
    }

    public static func macs() -> AsyncStream<[Mac]> {
        AsyncStream { stream in
            let browser = NWBrowser(for: .bonjour(type: LinkRules.service, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { results, _ in
                stream.yield(results.compactMap { if case .service(let name, _, _, _) = $0.endpoint { Mac(name: name, endpoint: $0.endpoint) } else { nil } }.sorted { $0.name < $1.name })
            }
            stream.onTermination = { _ in browser.cancel() }
            browser.start(queue: .global(qos: .userInitiated))
        }
    }

    /// Where it is right now. A connection is the system's own way to find out.
    public static func address(of mac: Mac) async throws -> URL {
        let parameters = NWParameters.tcp
        // An address that fits into a URL without the name of a network card.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: mac.endpoint, using: parameters)
        defer { connection.cancel() }
        let states = AsyncStream<NWConnection.State> { stream in
            connection.stateUpdateHandler = { stream.yield($0) }
            connection.start(queue: .global(qos: .userInitiated))
        }
        let clock = Task { try await Task.sleep(for: .seconds(5)); connection.cancel() }
        defer { clock.cancel() }
        for await state in states {
            switch state {
            case .ready:
                guard case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint, let url = URL(string: "https://\("\(host)".split(separator: "%")[0]):\(port.rawValue)") else { throw LinkError.unreachable }
                return url
            case .failed, .cancelled: throw LinkError.unreachable
            default: break
            }
        }
        throw LinkError.unreachable
    }
}
