import Foundation
import Link
import MusicLibrary
import Shared

/// The Mac's library for a phone that is allowed to ask. It only reads, but for SingBing's own playlists.
struct LibrarySharing: LinkSharing {
    let library: Library
    /// Where the times of the words are kept.
    var storage: Storage?
    /// The file, and the music folder it has to be in. In the app, `MusicFolder` says both.
    let place: @Sendable (Track) throws -> (file: URL, folder: URL)
    /// What was measured already. Nothing is measured because a phone asks.
    let measured: @Sendable (TrackID) async -> SongAnalysis?

    func tracks() async throws -> [Track] { try await library.tracks() + library.streams() }
    func track(_ id: TrackID) async throws -> Track? { try await library.tracks(ids: [id]).first }
    func playlists() async throws -> [LinkPlaylist] {
        var all: [LinkPlaylist] = []
        for list in try await library.playlists() {
            all.append(LinkPlaylist(id: list.id.value, name: list.name, songs: try await library.entries(of: list.id).map(\.track.id), isReadOnly: list.isAppleMusic))
        }
        return all
    }
    func file(of track: Track) async throws -> (file: URL, folder: URL) {
        try place(track)
    }
    func cover(_ id: CoverID, pixels: Int) async -> URL? {
        guard let size = CoverStore.Size(rawValue: pixels) else { return nil }
        return await library.covers.file(id, size)
    }
    func lyrics(for id: TrackID) async -> Lyrics? { (try? await library.lyrics(for: id)) ?? nil }
    func words(for id: TrackID) async -> Data? {
        guard let storage, let lyrics = await lyrics(for: id), let track = try? await track(id) else { return nil }
        return SungText.kept(id, lyrics, length: track.seconds, in: storage).flatMap { try? JSONEncoder().encode($0) }
    }
    func analysis(of id: TrackID) async -> SongAnalysis? { await measured(id) }

    /// `LinkHost` has refused Apple Music playlists already. `Library` refuses them again.
    func edit(_ edit: LinkEdit) async throws {
        switch edit {
        // The Mac gives it an ID of its own, which the phone hears with the next library.
        case .create(_, let name, let songs): try await library.createPlaylist(named: name, with: songs)
        case .rename(let id, let name): try await library.rename(PlaylistID(id), to: name)
        case .delete(let id): try await library.delete(PlaylistID(id))
        case .setSongs(let id, let songs):
            let id = PlaylistID(id), old = try await library.entries(of: id).map(\.id)
            // The new ones first, so that a fault in between loses nothing.
            try await library.add(songs, to: id)
            try await library.remove(Set(old), from: id)
        }
    }
}
