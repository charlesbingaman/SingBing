import Analysis
import Foundation
import Playback
import Shared

/// The addresses of covers in Apple's catalog, read a whole playlist at a time and kept. With one of them a cover is
/// there in a moment, where a search takes ten times as long.
actor CoverBook {
    private struct Kept: Codable { var read: Date?; var addresses: [String: String] = [:] }
    private static let file = "apple-covers", day = 86_400.0

    private let storage: Storage, power: any PowerSensing
    /// Gives the covers in parts. False if some couldn't be read.
    private let read: @Sendable (@Sendable ([AppleCatalog.ListedCover]) async -> Void) async throws -> Bool
    private let now: @Sendable () -> Date
    private var kept: Kept?
    private var run: Task<Void, Never>?

    init(_ storage: Storage, power: any PowerSensing = MacPower(), now: @escaping @Sendable () -> Date = { Date() },
         read: @escaping @Sendable (@Sendable ([AppleCatalog.ListedCover]) async -> Void) async throws -> Bool = AppleCatalog.listedCovers) {
        (self.storage, self.power, self.now, self.read) = (storage, power, now, read)
    }

    func address(of album: AlbumID, side: Int) -> URL? {
        load().addresses[album.value].flatMap { URL(string: $0.replacingOccurrences(of: "{w}", with: "\(side)").replacingOccurrences(of: "{h}", with: "\(side)")) }
    }

    /// Reads the playlists if one of these albums isn't known, and no more than once a day for the same ones.
    /// - Parameter isNew: playlists were just imported, so yesterday's answer doesn't count.
    func fill(for albums: Set<AlbumID>, isNew: Bool = false) async {
        if let run { return await run.value }
        let old = load()
        guard power.allowance() != .nothing, albums.contains(where: { !$0.value.hasSuffix("\u{1F}") && old.addresses[$0.value] == nil }) else { return }
        if !isNew, let last = old.read, abs(now().timeIntervalSince(last)) < Self.day { return }
        let task = Task(priority: .utility) {
            let isWhole = (try? await read { [weak self] part in await self?.take(part) }) == true
            // What couldn't be read is asked for at the next start.
            if isWhole { kept?.read = now() }
            if let kept { try? storage.save(kept, Self.file) }
        }
        run = task
        await task.value
        run = nil
    }

    private func take(_ part: [AppleCatalog.ListedCover]) { for one in part { kept?.addresses[one.album.value] = one.address } }

    private func load() -> Kept {
        if let kept { return kept }
        let new = storage.load(Kept.self, Self.file) ?? Kept()
        kept = new
        return new
    }
}
