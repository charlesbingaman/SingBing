import Analysis
import Foundation

/// The same words as in Sources/Measurer/main.swift.
@objc(SingBingMeasuring) private protocol MeasuringService {
    func measure(_ bookmark: Data, reply: @escaping @Sendable (Data?, String?) -> Void)
}

/// Has songs measured by the helper in the bundle, which can crash without stopping the music.
///
///     let client = MeasurerClient()
///     SongAnalyzer(storage: storage, source: folder, measurer: { try await client.measure($0) })
actor MeasurerClient {
    /// The helper couldn't be reached, ended early, or gave no reason. The song may be tried again another time.
    struct Failure: Error { var reason: String }

    /// The helper keeps about 600 MB, so it goes soon after the last song.
    private static let rest = Duration.seconds(5)
    private var connection: NSXPCConnection?
    /// Counts the connections, so that a late cancel can't close a newer one.
    private var number = 0
    private var running = 0
    private var closing: Task<Void, Never>?

    /// SingBing must have the file open to it, as it has while the music folder is open.
    func measure(_ url: URL) async throws -> Measured {
        // Opens this one file to the helper, until the helper is done with it. Nothing is written to the file.
        let bookmark = try url.bookmarkData()
        try Task.checkCancellation()
        closing?.cancel()
        running += 1
        let connection = connected(), mine = number
        defer {
            running -= 1
            if running == 0 { closeSoon() }
        }
        let answer = Answer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                answer.wait(continuation)
                let helper = connection.remoteObjectProxyWithErrorHandler { answer.give(.failure(Failure(reason: $0.localizedDescription))) } as? any MeasuringService
                guard let helper else { return answer.give(.failure(Failure(reason: "No helper."))) }
                helper.measure(bookmark) { data, fault in
                    answer.give(Result {
                        if let fault = fault.flatMap(MeasuringFault.init) { throw fault }
                        guard let data else { throw Failure(reason: "The helper couldn't measure it.") }
                        return try JSONDecoder().decode(Measured.self, from: data)
                    })
                }
            }
        } onCancel: {
            answer.give(.failure(CancellationError()))
            Task { await self.close(mine) }
        }
    }

    private func connected() -> NSXPCConnection {
        if let connection { return connection }
        let fresh = NSXPCConnection(serviceName: "com.charlesbingaman.singbing.measurer")
        fresh.remoteObjectInterface = NSXPCInterface(with: (any MeasuringService).self)
        fresh.resume()
        connection = fresh
        number += 1
        return fresh
    }

    private func closeSoon() {
        closing = Task {
            do { try await Task.sleep(for: Self.rest, tolerance: .seconds(2)) } catch { return }
            if running == 0 { close(number) }
        }
    }

    /// The helper ends when its connection does, also in the middle of a song.
    private func close(_ which: Int) {
        guard which == number else { return }
        connection?.invalidate()
        connection = nil
    }
}

/// Passes on the first answer and drops the others.
private final class Answer: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Measured, any Error>?
    private var early: Result<Measured, any Error>?

    func wait(_ new: CheckedContinuation<Measured, any Error>) {
        let early = lock.withLock {
            if self.early == nil { continuation = new }
            return self.early
        }
        if let early { new.resume(with: early) }
    }

    func give(_ result: Result<Measured, any Error>) {
        let waiting = lock.withLock {
            if early == nil { early = result }
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
