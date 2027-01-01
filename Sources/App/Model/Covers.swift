import AppKit
import ImageIO
import MediaPlayer
import MusicLibrary
import Shared

/// Covers in memory. The library has each in three sizes on disk. Two views that want the same one share the load.
@MainActor final class Covers {
    private let store: CoverStore
    private let cache = NSCache<NSString, CGImage>()
    private var loading: [String: Task<CGImage?, Never>] = [:]

    init(_ store: CoverStore) {
        self.store = store
        cache.totalCostLimit = 200 << 20
    }

    private func key(_ id: CoverID, _ size: CoverStore.Size) -> String { "\(size.rawValue)/\(id.value)" }
    /// At once, if it is in memory.
    func ready(_ id: CoverID, _ size: CoverStore.Size) -> CGImage? { cache.object(forKey: key(id, size) as NSString) }

    func image(_ id: CoverID, _ size: CoverStore.Size) async -> CGImage? {
        let key = key(id, size)
        if let image = cache.object(forKey: key as NSString) { return image }
        if let task = loading[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { [store] () -> CGImage? in
            guard let url = await store.file(id, size), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    func artwork(_ id: CoverID) async -> MPMediaItemArtwork? {
        guard let image = await image(id, .large) else { return nil }
        return Self.artwork(image)
    }
    /// Control Center asks for the picture on a thread of its own, so the closure may not belong to the main actor.
    nonisolated private static func artwork(_ image: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: image.width, height: image.height)
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: image, size: size) }
    }
}
