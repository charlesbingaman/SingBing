import Foundation

/// Where a song's sound comes from. Today a file in the chosen folder, later perhaps a home server.
public protocol AudioSource: Sendable {
    /// An address that can be read, or an error that says why there is none.
    func address(of track: Track) throws -> URL
}

public enum SourceError: Error, Equatable, Sendable {
    case noFolder
    case missing(String)
    case protected
    case unsupported
}

/// SingBing's own files. It refuses any place inside the music folder, so no module can write there by mistake.
public struct Storage: Sendable {
    public enum Fault: Error, Equatable { case insideMusic, badName }

    public let root: URL

    /// - Parameter music: folders that must never be written to.
    public init(root: URL, neverInside music: [URL]) throws {
        let own = Self.parts(root)
        guard !music.contains(where: { own.starts(with: Self.parts($0)) }) else { throw Fault.insideMusic }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root
    }

    /// The file for a name such as "covers/ab12". Names that lead out of the storage are refused.
    public func file(_ name: String) throws -> URL {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard !name.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw Fault.badName }
        return root.appending(path: name)
    }

    public func read(_ name: String) -> Data? { try? Data(contentsOf: file(name), options: .mappedIfSafe) }

    /// All or nothing: a crash leaves the old file.
    public func write(_ data: Data, to name: String) throws {
        let file = try file(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    public func load<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
        read(name).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    public func save(_ value: some Encodable, _ name: String) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try write(encoder.encode(value), to: name)
    }

    public func remove(_ name: String) throws {
        let file = try file(name)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    /// Links are followed, and capital letters don't count, as on the Mac's disk. A folder that doesn't
    /// exist yet is resolved through the nearest one that does.
    private static func parts(_ url: URL) -> [String] {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return (existing.resolvingSymlinksInPath().pathComponents + rest).map { $0.lowercased() }
    }
}
