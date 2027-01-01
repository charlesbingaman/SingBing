// Measures songs for SingBing in a process of its own: Apple's analysis can crash, and keeps about 600 MB.
// It has no network and no folders. SingBing hands it one file at a time, only to read.
// SingBing closes the connection when there is nothing left to measure, and this process ends with it.
import Analysis
import Foundation
import Synchronization

/// The same words as in Sources/App/MeasurerClient.swift.
@objc(SingBingMeasuring) protocol MeasuringService {
    /// Answers with a `Measured` as JSON, or with the name of a `MeasuringFault`, or with neither.
    func measure(_ bookmark: Data, reply: @escaping @Sendable (Data?, String?) -> Void)
}

final class Service: NSObject, MeasuringService, NSXPCListenerDelegate, Sendable {
    private let open = Mutex(0)

    func measure(_ bookmark: Data, reply: @escaping @Sendable (Data?, String?) -> Void) {
        Task.detached(priority: .utility) {
            var stale = false
            guard let file = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) else { return reply(nil, nil) }
            // Resolving opened the file to this process.
            defer { file.stopAccessingSecurityScopedResource() }
            do { reply(try JSONEncoder().encode(await measureSong(at: file)), nil) } catch { reply(nil, (error as? MeasuringFault)?.rawValue) }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: (any MeasuringService).self)
        connection.exportedObject = self
        open.withLock { $0 += 1 }
        connection.invalidationHandler = { [self] in
            if open.withLock({ $0 -= 1; return $0 }) == 0 { exit(0) }
        }
        connection.resume()
        return true
    }
}

let service = Service()
let listener = NSXPCListener.service()
listener.delegate = service
listener.resume()
