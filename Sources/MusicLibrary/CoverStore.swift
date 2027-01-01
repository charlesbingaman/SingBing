import CryptoKit
import Foundation
import ImageIO
import Shared
import UniformTypeIdentifiers

/// Covers in the app's own folder. Each picture is kept once, however many songs carry it.
public actor CoverStore {
    /// Longest side in pixels.
    public enum Size: Int, CaseIterable, Sendable { case row = 128, card = 480, large = 1200 }

    private let storage: Storage
    private var making: [String: Task<URL?, Never>] = [:]

    init(storage: Storage) { self.storage = storage }

    /// Keeps a picture as it is and names it after its content. Nil when it is no picture.
    public nonisolated func keep(_ data: Data) -> CoverID? {
        guard (try? ArtworkCheck.facts(data)) != nil else { return nil }
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        if existing(name) == nil, (try? storage.write(data, to: "covers/" + name)) == nil { return nil }
        return CoverID(name)
    }

    /// The picture as it came.
    public nonisolated func original(_ id: CoverID) -> URL? { existing(id.value) }

    /// A smaller JPEG, made on the first request. Requests for the same one share the work.
    public func file(_ id: CoverID, _ size: Size) async -> URL? {
        let name = "\(id.value)-\(size.rawValue).jpg"
        if let done = existing(name) { return done }
        if let running = making[name] { return await running.value }
        guard let source = existing(id.value) else { return nil }
        let storage = storage
        let task = Task.detached(priority: .userInitiated) { () -> URL? in
            guard let small = Self.shrink(source, pixels: size.rawValue), (try? storage.write(small, to: "covers/" + name)) != nil else { return nil }
            return try? storage.file("covers/" + name)
        }
        making[name] = task
        defer { making[name] = nil }
        return await task.value
    }

    private nonisolated func existing(_ name: String) -> URL? {
        guard let url = try? storage.file("covers/" + name), FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
    }

    private static func shrink(_ source: URL, pixels: Int) -> Data? {
        guard let image = (try? Data(contentsOf: source, options: .mappedIfSafe)).flatMap({ try? ArtworkCheck.image($0, side: pixels) }) else { return nil }
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }
}
