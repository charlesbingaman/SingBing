import Foundation
import Shared
import Synchronization

/// Makes and opens the system's bookmarks. Replaced in tests.
public protocol Bookmarking: Sendable {
    func bookmark(for url: URL) throws -> Data
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool)
    func start(_ url: URL) -> Bool
    func stop(_ url: URL)
}

public struct ReadOnlyBookmarks: Bookmarking {
    public init() {}
    public func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }
    public func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        // No dialogs and no mounting of disks while the app starts.
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
        return (url, stale)
    }
    public func start(_ url: URL) -> Bool { url.startAccessingSecurityScopedResource() }
    public func stop(_ url: URL) { url.stopAccessingSecurityScopedResource() }
}

/// The music folder the person picked. Access is read-only and survives a restart.
public final class MusicFolder: AudioSource {
    public enum Status: Sendable, Equatable {
        case notChosen
        /// Chosen, but out of reach: its disk is not connected, or it is gone. The last known place.
        case away(URL)
        case ready(URL)
    }

    private struct Saved: Codable { var path: String; var bookmark: Data }
    private struct State { var saved: Saved?; var open: URL?; var needsStop = false }

    private static let file = "access"
    private let storage: Storage
    private let bookmarks: any Bookmarking
    private let state: Mutex<State>

    public init(storage: Storage, bookmarks: any Bookmarking = ReadOnlyBookmarks()) {
        self.storage = storage
        self.bookmarks = bookmarks
        state = Mutex(State(saved: storage.load(Saved.self, Self.file)))
        retry()
    }

    public var status: Status {
        state.withLock { state in
            if let url = state.open { return .ready(url) }
            return state.saved.map { .away(URL(filePath: $0.path, directoryHint: .isDirectory)) } ?? .notChosen
        }
    }

    /// Call with a folder that has just come from the Open panel or was dropped on the app. It replaces the one before.
    public func choose(_ url: URL) throws {
        // Access has to be open before a bookmark can be made. False only means that it already was.
        let started = bookmarks.start(url)
        do {
            let saved = Saved(path: url.standardizedFileURL.path, bookmark: try bookmarks.bookmark(for: url))
            try state.withLock { state in
                try storage.save(saved, Self.file)
                close(&state)
                state = State(saved: saved, open: url, needsStop: started)
            }
        } catch {
            if started { bookmarks.stop(url) }
            throw error
        }
    }

    public func forget() throws {
        try state.withLock { state in
            try storage.remove(Self.file)
            close(&state)
            state = State()
        }
    }

    /// Tries again when the folder was out of reach, such as after a disk was connected.
    public func retry() {
        state.withLock { state in
            guard state.open == nil, let saved = state.saved, let (url, stale) = try? bookmarks.resolve(saved.bookmark), bookmarks.start(url) else { return }
            state.open = url
            state.needsStop = true
            var fresh = saved
            fresh.path = url.standardizedFileURL.path
            if stale, let bookmark = try? bookmarks.bookmark(for: url) { fresh.bookmark = bookmark }
            guard fresh.path != saved.path || fresh.bookmark != saved.bookmark else { return }
            state.saved = fresh
            try? storage.save(fresh, Self.file)
        }
    }

    /// Also for Apple Music downloads: only Apple's own player can open them, and whoever asks decides whether to try.
    public func address(of track: Track) throws -> URL {
        if track.access == .unsupported { throw SourceError.unsupported }
        guard case .ready(let folder) = status else { throw SourceError.noFolder }
        let url = folder.appending(path: track.path)
        // A path from a damaged database, or a link in the folder, can't lead out of it or to a device.
        guard !track.path.isEmpty, !track.path.split(separator: "/").contains("..") else { throw SourceError.missing(track.path) }
        // Lossless downloads are folders. All other songs are files.
        let isThere = track.access == .protected && url.pathExtension.lowercased() == "movpkg"
            ? (try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).map { $0.isDirectory == true && $0.isSymbolicLink != true } == true && SafeFile.isInside(url, folder)
            : (try? SafeFile.open(url, within: folder)) != nil
        guard isThere else { throw SourceError.missing(track.path) }
        return url
    }

    private func close(_ state: inout State) {
        if state.needsStop, let url = state.open { bookmarks.stop(url) }
    }
}
