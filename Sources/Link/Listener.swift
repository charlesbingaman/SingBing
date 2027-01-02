import Foundation
import Network
import os
import Security

/// Takes requests from the home network and hands them to the host. Nothing listens until `start`, and nothing after `stop`.
public actor LinkListener {
    private static let log = Logger(subsystem: "SingBing", category: "link")
    private static let queue = DispatchQueue(label: "SingBing.Link", qos: .userInitiated)
    private let host: LinkHost
    private var listener: NWListener?
    private var open: [ObjectIdentifier: NWConnection] = [:]
    static let mostConnections = 24

    public init(_ host: LinkHost) { self.host = host }

    /// - Parameter name: shown on the phone. Nil says nothing on the network, for tests.
    public func start(_ identity: LinkIdentity, name: String?) async throws -> UInt16 {
        stop()
        guard let paper = sec_identity_create(try identity.identity()) else { throw LinkIdentity.Fault.unusable }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, paper)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        let parameters = NWParameters(tls: tls)
        // Only devices on the same network.
        parameters.acceptLocalOnly = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        let new = try NWListener(using: parameters, on: .any)
        if let name { new.service = .init(name: name, type: LinkRules.service) }
        new.newConnectionHandler = { [weak self] connection in Task { await self?.take(connection) } }
        listener = new
        return try await withCheckedThrowingContinuation { done in
            nonisolated(unsafe) var isDone = false
            new.stateUpdateHandler = { state in
                guard !isDone else { return }
                switch state {
                case .ready: isDone = true; done.resume(returning: new.port?.rawValue ?? 0)
                case .failed(let error): isDone = true; done.resume(throwing: error)
                case .cancelled: isDone = true; done.resume(throwing: CancellationError())
                default: break
                }
            }
            new.start(queue: Self.queue)
        }
    }
    /// Also ends what is going on, so that off means off at once.
    public func stop() {
        listener?.cancel()
        listener = nil
        for connection in open.values { connection.cancel() }
    }

    private func take(_ connection: NWConnection) {
        guard listener != nil, open.count < Self.mostConnections else { return connection.cancel() }
        open[ObjectIdentifier(connection)] = connection
        connection.start(queue: Self.queue)
        Task {
            await Self.serve(connection, host)
            connection.cancel()
            open[ObjectIdentifier(connection)] = nil
        }
    }

    private static func serve(_ connection: NWConnection, _ host: LinkHost) async {
        var waiting = Data()
        do {
            while let request = try await next(connection, &waiting) { try await send(await host.answer(request), on: connection) }
        } catch HTTP.Fault.bad(let status) { try? await send(.status(status), on: connection) } catch { log.debug("A connection ended") }
    }

    private static func next(_ connection: NWConnection, _ waiting: inout Data) async throws -> Request? {
        // Whoever takes longer than half a minute for a request is let go, also if it comes in crumbs.
        let clock = limit(connection)
        defer { clock.cancel() }
        while true {
            if let (request, used) = try HTTP.parse(waiting) { waiting = Data(waiting.dropFirst(used)); return request }
            guard let more = try await receive(connection) else { return nil }
            waiting += more
        }
    }

    private static func limit(_ connection: NWConnection) -> Task<Void, any Error> { Task { try await Task.sleep(for: .seconds(30)); connection.cancel() } }

    private static func receive(_ connection: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isEnd, error in
                if let error { done.resume(throwing: error) } else if let data, !data.isEmpty { done.resume(returning: data) } else { done.resume(returning: isEnd ? nil : Data()) }
            }
        }
    }

    private static func send(_ response: Response, on connection: NWConnection) async throws {
        func put(_ data: Data) async throws {
            let clock = limit(connection)
            defer { clock.cancel() }
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                connection.send(content: data, completion: .contentProcessed { error in if let error { done.resume(throwing: error) } else { done.resume() } })
            }
        }
        switch response.body {
        case .data(let data): try await put(HTTP.head(response, count: Int64(data.count)) + data)
        case .file(let handle, let from, let count):
            defer { try? handle.close() }
            try await put(HTTP.head(response, count: count))
            try handle.seek(toOffset: UInt64(from))
            var left = count
            while left > 0 {
                guard let part = try handle.read(upToCount: Int(min(left, 1 << 18))), !part.isEmpty else { throw HTTP.Fault.short }
                try await put(part)
                left -= Int64(part.count)
            }
        }
    }
}

/// As much of HTTP/1.1 as the phone speaks.
enum HTTP {
    enum Fault: Error, Equatable { case bad(Int), short }
    static let mostHead = 8 << 10, mostBody = 4 << 20

    /// Nil while it isn't complete.
    static func parse(_ data: Data) throws -> (Request, used: Int)? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > mostHead { throw Fault.bad(431) }
            return nil
        }
        let headSize = data.distance(from: data.startIndex, to: end.lowerBound)
        guard headSize <= mostHead, let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw Fault.bad(400) }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2] == "HTTP/1.1", ["GET", "POST"].contains(first[0]), first[1].hasPrefix("/"), first[1].utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { throw Fault.bad(400) }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { throw Fault.bad(400) }
            let name = line[..<colon].lowercased()
            // Two lengths, or a body whose length isn't said, are how one request is hidden in another.
            guard headers[name] == nil || !["content-length", "authorization"].contains(name), name != "transfer-encoding" else { throw Fault.bad(400) }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var count = 0
        if let length = headers["content-length"] {
            guard !length.isEmpty, length.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let number = Int(length) else { throw Fault.bad(400) }
            guard number <= mostBody else { throw Fault.bad(413) }
            count = number
        }
        let start = headSize + 4
        guard data.count >= start + count else { return nil }
        return (Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(data.dropFirst(start).prefix(count))), start + count)
    }

    static func head(_ response: Response, count: Int64) -> Data {
        var text = "HTTP/1.1 \(response.status) \(response.status < 400 ? "OK" : "No")\r\nCache-Control: no-store\r\n"
        if response.status != 204, response.status != 304 { text += "Content-Type: \(response.type)\r\nContent-Length: \(count)\r\n" }
        for (name, value) in response.headers.sorted(by: { $0.key < $1.key }) { text += "\(name): \(value)\r\n" }
        return Data((text + "\r\n").utf8)
    }
}
