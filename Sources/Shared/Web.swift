import Foundation

/// The online services SingBing may ask, each behind its own switch.
public enum WebService: String, CaseIterable, Codable, Sendable {
    case musicBrainz, coverArtArchive, lrclib, wikipedia
    /// The pictures of Apple's catalog. The names are asked for through MusicKit.
    case appleMusic
}

public enum WebError: Error, Equatable, Sendable {
    /// Not an approved address, or a reply that leads to one.
    case refused
    case offline
    /// The service asked for a pause. Try again much later.
    case busy
    case notFound
    case tooLarge, unexpectedType, failed
    case status(Int)
}

/// The only way to the network, built in AppSecurity. Song info asks through it.
public protocol WebReading: Sendable {
    /// Query values are given as they are and encoded here.
    func get(_ service: WebService, path: String, query: [(name: String, value: String)]) async throws -> Data
    /// An address that the service itself gave. Refused if it leads anywhere else.
    func get(_ service: WebService, at address: URL) async throws -> Data
}
public extension WebReading {
    func get(_ service: WebService, at address: URL) async throws -> Data { throw WebError.refused }
}
