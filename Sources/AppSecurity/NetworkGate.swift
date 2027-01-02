import Foundation
import Shared
import Synchronization

/// The only way out to the network. It only asks the approved services, only over HTTPS, and only reads.
/// It keeps no cookies, sends nothing that names the person, and obeys each service's limits.
public final class NetworkGate: WebReading {
    /// A generic name, on purpose: the services want one, and it says nothing about who is listening.
    public static let agent = "MacMusicPlayer/1.0"

    private let session: URLSession
    private let lanes: [WebService: Lane]

    public convenience init() { self.init(protocols: nil, pause: nil) }

    init(protocols: [AnyClass]?, pause: Duration?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": Self.agent, "Accept-Language": "en"]
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.allowsConstrainedNetworkAccess = false // Low Data Mode
        if let protocols { configuration.protocolClasses = protocols }
        session = URLSession(configuration: configuration)
        lanes = Dictionary(uniqueKeysWithValues: WebService.allCases.map { ($0, Lane(pause: pause ?? ServiceRules($0).pause)) })
    }

    deinit { session.invalidateAndCancel() }

    public func get(_ service: WebService, path: String, query: [(name: String, value: String)]) async throws -> Data {
        try await read(service, Self.address(service, path: path, query: query))
    }

    public func get(_ service: WebService, at address: URL) async throws -> Data {
        guard ServiceRules(service).allows(address) else { throw WebError.refused }
        return try await read(service, address)
    }

    private func read(_ service: WebService, _ url: URL) async throws -> Data {
        try await lanes[service]!.run { [session] in
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(ServiceRules(service).types.sorted().joined(separator: ", "), forHTTPHeaderField: "Accept")
            return try await Download(service: service).run(request, in: session)
        }
    }

    static func address(_ service: WebService, path: String, query: [(name: String, value: String)]) throws -> URL {
        let rules = ServiceRules(service)
        guard path.hasPrefix("/"), !path.contains("//"), !path.split(separator: "/").contains(".."), !path.contains("?") else { throw WebError.refused }
        // Everything but letters, digits and -._~ is encoded, so a name can't add a parameter of its own.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = rules.host
        parts.path = path
        if !query.isEmpty { parts.percentEncodedQuery = query.map { encode($0.name) + "=" + encode($0.value) }.joined(separator: "&") }
        guard let url = parts.url, url.host == rules.host, rules.allows(url) else { throw WebError.refused }
        return url
    }
}

/// Requests to one service, one after the other with a pause between them.
private actor Lane {
    private let clock = ContinuousClock()
    private let pause: Duration
    private var last: Task<Void, Never>?
    private var notBefore: ContinuousClock.Instant

    init(pause: Duration) {
        self.pause = pause
        notBefore = clock.now
    }

    func run(_ work: @escaping @Sendable () async throws -> Data) async throws -> Data {
        let previous = last
        let task = Task {
            await previous?.value
            return try await attempt(work)
        }
        last = Task { _ = await task.result }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func attempt(_ work: @Sendable () async throws -> Data) async throws -> Data {
        var tries = 0
        while true {
            try Task.checkCancellation()
            // A long wait the service asked for is not sat out here. The caller tries again later.
            if notBefore - clock.now > .seconds(15) { throw WebError.busy }
            try await clock.sleep(until: notBefore)
            do {
                let data = try await work()
                notBefore = clock.now + pause
                return data
            } catch let wait as RetryLater {
                tries += 1
                // At least what the service asked for, and up to 30 % more so that not all clients return at once.
                let seconds = max(wait.seconds, Double(1 << (tries - 1))) * Double.random(in: 1...1.3)
                notBefore = clock.now + .seconds(seconds)
                // MusicBrainz often turns requests away for a moment when it is full.
                if tries > 4 { throw WebError.busy }
            } catch {
                notBefore = clock.now + pause
                throw error
            }
        }
    }
}

private struct RetryLater: Error { let seconds: Double }

/// One download. Stops as soon as a reply is too large, of the wrong type, or leads somewhere else.
private final class Download: NSObject, URLSessionDataDelegate {
    private struct State {
        var data = Data()
        var problem: (any Error)?
        var continuation: CheckedContinuation<Data, any Error>?
    }

    private let rules: ServiceRules
    private let state = Mutex(State())

    init(service: WebService) { rules = ServiceRules(service) }

    func run(_ request: URLRequest, in session: URLSession) async throws -> Data {
        let task = session.dataTask(with: request)
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock { $0.continuation = continuation }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    private func stop(_ task: URLSessionTask, _ problem: any Error) {
        state.withLock { if $0.problem == nil { $0.problem = problem } }
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, rules.allows(url) else {
            stop(task, WebError.refused)
            return nil
        }
        return request
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        guard let response = response as? HTTPURLResponse else { stop(dataTask, WebError.failed); return .cancel }
        let problem: (any Error)? = switch response.statusCode {
        case 200: nil
        case 404: WebError.notFound
        case 429, 503: RetryLater(seconds: response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init).map { min(max($0, 0), 86_400) } ?? 0)
        default: WebError.status(response.statusCode)
        }
        if let problem { stop(dataTask, problem); return .cancel }
        guard let type = response.mimeType?.lowercased(), rules.types.contains(type) else { stop(dataTask, WebError.unexpectedType); return .cancel }
        if response.expectedContentLength > Int64(rules.maxBytes) { stop(dataTask, WebError.tooLarge); return .cancel }
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Counted after unpacking, so a small reply can't unfold into a huge one.
        let tooLarge = state.withLock { state in
            state.data.append(data)
            return state.data.count > rules.maxBytes
        }
        if tooLarge { stop(dataTask, WebError.tooLarge) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, result): (CheckedContinuation<Data, any Error>?, Result<Data, any Error>) = state.withLock { state in
            defer { state.continuation = nil }
            if let problem = state.problem { return (state.continuation, .failure(problem)) }
            guard let error else { return (state.continuation, .success(state.data)) }
            return (state.continuation, .failure(Self.translate(error)))
        }
        continuation?.resume(with: result)
    }

    private static func translate(_ error: any Error) -> any Error {
        switch (error as? URLError)?.code {
        case .cancelled: CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
             .dataNotAllowed, .internationalRoamingOff: WebError.offline
        default: WebError.failed
        }
    }
}
